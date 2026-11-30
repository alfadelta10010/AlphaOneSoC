// Bench actor (BENCH=1 only): the pins side of tb/tb_tt_um.v's cue handler, in logic, because the cues must be
// answered inside MB_CUE_WAIT = 3000 clocks (57 us) and a host's USB round trip is much longer.
// Everything here is outside the SoC: it reads uo_out / uio_oe passively and changes only what the board's pins
// and the host could change: ui_in bits, the UART line into ui_in[3], and rst_n (a pulse).
//
//  * decodes the SoC's own UART TX (uo_out[4]) at BITCLK clocks per bit: frames 0x10 code (a cue), 0x11 w32 (VALUE);
//  * on the n-th cue (n = 0..15) runs table entry n (tA, tB, tC, ..., written by the host over the bridge, word address 0x40 + 8 n + j, j = 0 tA, 1 tB, 2 tC):
//      tA = {fe_set, fe_clr, fv_set, fv_clr}  force-enable / force-value bits of ui_in (bit 3 is the UART, never forced)
//      tB[3:0]  tx mode: 0 none, 1 byte TXBYTE, 2 byte = low byte of the last VALUE, 3 byte 'a' + cue index,
//               4 pattern 0x20 + (7 k + 3) mod 95 for tB[15:8] characters (held while CTS_EN and uo_out[5] is high)
//      tB[16] load pad word tC, [17] gamepad continuous on, [18] off, [19] one 12-bit frame, [20] arm: the next reboot
//             hold gets a pin reset (PRN clocks) with tB[31:24] ORed into the forced ui_in, [21] arm the power-off
//             script (watch the hold 5,000 clocks, move inputs, send 0xA5, end with a pin reset and ui_in[7] = 1),
//             [22] pulse rst_n now
//    and logs that moment (16 words, see LOG_WORDS in tools/bench.py): timestamp, code, uo_out, tx counters, the last
//    VALUE, period / high-time meters of uo_out[6] and [7] since the previous cue; then clears the meters;
//  * a SNES gamepad emulator on ui_in[4..6] with the timing of tb/gamepad_model.v;
//  * a passive SSD1331 SPI sniffer (CS uo[0], MOSI uo[1], D/C uo[2], SCK uo[3]): {dc, byte} list;
//  * hold-window classification as tb_tt_um's sw_st (a hold = uio_oe[3] low, 3 clocks after the SoC's reset release).
module bench_actor (
    input  wire        clk,
    input  wire        rst_n,        // async low: ck_rst & locked
    input  wire        run_start,    // 1 clock: the bridge released the SoC (a new run)
    input  wire        soc_run,      // rst_n_r: the SoC's reset after the stretch
    input  wire [7:0]  uo_out,
    input  wire [7:0]  uio_oe,
    input  wire [7:0]  ui_phys,      // the wrapper's ui_in before the actor
    output wire [7:0]  ui_out,
    output wire        soc_rst_n,    // rst_n of the SoC: soc_run with the actor's pulses
    input  wire        we,
    input  wire [7:0]  addr,
    input  wire [31:0] wdata,
    output reg  [31:0] rdata
);
    // ---------------------------------------------------------------- config registers
    reg [7:0]  fe = 0, fv = 0;
    reg [15:0] bitclk = 16'd464;      // SoC UART clocks per bit (16 * divisor)
    reg [7:0]  txbyte = 0;
    reg        cts_en = 0;
    reg [16:0] gp_half = 17'd263, gp_half1 = 17'd4;
    reg [31:0] gp_frame = 32'd52632;
    reg [25:0] padw = 26'h0;          // {present1, present0, pad1, pad0}
    reg        gp_en = 0;
    reg [7:0]  prn = 8'd2;            // pin reset length, clocks
    reg [31:0] tA [0:15];             // 0x40 + 8 k + j: j = 0 tA, 1 tB, 2 tC (pad word), 3 eh6, 4 ep6, 5 eh7, 6 ep7
    reg [31:0] tB [0:15];
    reg [31:0] tC [0:15];
    reg [31:0] tD [0:15], tE [0:15], tF [0:15], tG [0:15];
    reg [8:0]  logsel = 0;            // {entry[3:0], word[4:0]}
    reg [6:0]  oled_sel = 0;
    reg [7:0]  oled_n = 0;
    always @(posedge clk) if (we && addr >= 8'h40 && addr < 8'hC0) begin
        case (addr[2:0])
            3'd0: tA[addr[7:3] - 5'd8] <= wdata;
            3'd1: tB[addr[7:3] - 5'd8] <= wdata;
            3'd2: tC[addr[7:3] - 5'd8] <= wdata;
            3'd3: tD[addr[7:3] - 5'd8] <= wdata;
            3'd4: tE[addr[7:3] - 5'd8] <= wdata;
            3'd5: tF[addr[7:3] - 5'd8] <= wdata;
            default: if (addr[2:0] == 3'd6) tG[addr[7:3] - 5'd8] <= wdata;
        endcase
    end

    // ---------------------------------------------------------------- run state
    reg [31:0] ts = 0;
    reg [7:0]  cue_n = 0;
    reg [31:0] last_val = 0;
    reg [7:0]  cue_code = 0;
    reg        cue_p = 0;
    reg [1:0]  age = 0;
    reg        act_rst_n = 1'b1;
    wire       soc_run_i = soc_run & act_rst_n;
    always @(posedge clk) age <= soc_run_i ? (age == 2'd3 ? 2'd3 : age + 1'b1) : 2'd0;
    wire hold_cond = soc_run_i && age == 2'd3 && !uio_oe[3];
    reg  arm_hold = 0;
    wire hold_fire = arm_hold && hold_cond;
    assign soc_rst_n = act_rst_n & ~hold_fire;

    // ---------------------------------------------------------------- SoC UART receive (uo_out[4])
    reg [1:0]  rxs = 2'b11;
    reg [15:0] rxc = 0;
    reg [3:0]  rxb = 0;
    reg [7:0]  rxsh = 0, rxd = 0;
    reg        rxv = 0;
    always @(posedge clk) begin
        rxv <= 1'b0; rxs <= {rxs[0], uo_out[4]};
        if (!soc_run) rxb <= 0;
        else if (rxb == 0) begin
            if (!rxs[1]) begin rxb <= 1; rxc <= {1'b0, bitclk[15:1]}; end
        end else if (rxc != 0) rxc <= rxc - 1'b1;
        else begin
            rxc <= bitclk - 1'b1;
            if (rxb == 1) begin if (rxs[1]) rxb <= 0; else rxb <= 2; end
            else if (rxb <= 9) begin rxsh <= {rxs[1], rxsh[7:1]}; rxb <= rxb + 1'b1; end
            else begin rxb <= 0; if (rxs[1]) begin rxv <= 1'b1; rxd <= rxsh; end end
        end
    end
    // frame parser: tag 0x10 + code = a cue; 0x11 / 0x12 / 0x13 + 4 bytes = VALUE / VALUE2 / FINISH; every other byte is text
    reg [1:0]  fst = 0, ftag = 0, fn = 0;
    reg [23:0] facc = 0;
    reg [31:0] vals [0:31];
    reg [7:0]  text [0:127];
    reg [5:0]  nvals = 0;
    reg [7:0]  ntext = 0;
    reg [31:0] v2 = 0, fin = 0;
    reg        v2_seen = 0, fin_seen = 0;
    reg [4:0]  vsel = 0;
    reg [4:0]  tsel = 0;
    always @(posedge clk) begin
        cue_p <= 1'b0;
        if (run_start) begin fst <= 0; nvals <= 0; ntext <= 0; v2_seen <= 0; fin_seen <= 0; end
        else if (rxv) case (fst)
            2'd0: if (rxd == 8'h10) fst <= 2'd1;
                  else if (rxd >= 8'h11 && rxd <= 8'h13) begin fst <= 2'd2; ftag <= rxd[1:0]; fn <= 0; end
                  else begin
                      if (ntext < 8'd128) text[ntext[6:0]] <= rxd;
                      if (ntext != 8'hFF) ntext <= ntext + 1'b1;
                  end
            2'd1: begin fst <= 0; cue_code <= rxd; cue_p <= 1'b1; end
            default: begin
                facc[8*fn +: 8] <= rxd; fn <= fn + 1'b1;
                if (fn == 2'd3) begin
                    fst <= 0;
                    if (ftag == 2'b01) begin
                        last_val <= {rxd, facc};
                        if (nvals < 6'd32) vals[nvals[4:0]] <= {rxd, facc};
                        if (nvals != 6'd63) nvals <= nvals + 1'b1;
                    end else if (ftag == 2'b10) begin v2 <= {rxd, facc}; v2_seen <= 1'b1; end
                    else begin fin <= {rxd, facc}; fin_seen <= 1'b1; end
                end
            end
        endcase
    end

    // ---------------------------------------------------------------- the cue
    wire [31:0] cA = tA[cue_n[3:0]], cB = tB[cue_n[3:0]], cC = tC[cue_n[3:0]];
    wire        cue_in = cue_n < 16;
    wire        cue_go = cue_p && cue_in;

    // meters of uo_out[6] and [7] since the last cue, against the expectations of the cue that started the phase
    reg  [31:0] eh6 = 0, ep6 = 0, eh7 = 0, ep7 = 0;
    wire [9*32-1:0] m6o, m7o;
    bench_meter m6 (.clk(clk), .clr(cue_p | run_start), .s(uo_out[6]), .eh(eh6), .ep(ep6), .o(m6o));
    bench_meter m7 (.clk(clk), .clr(cue_p | run_start), .s(uo_out[7]), .eh(eh7), .ep(ep7), .o(m7o));
    // m*o words: 0 n_per, 1 per_ok, 2 n_pulse, 3 hi_ok, 4 n_hi, 5 pmin, 6 pmax, 7 hmin, 8 hmax

    // the log: 24 words a cue
    reg  [7:0]   tx_sent = 0, tx_rem = 0;
    reg  [767:0] logmem [0:15];
    wire [31:0]  lw0 = ts, lw1 = {cue_code, uo_out, tx_sent, cue_n}, lw2 = last_val, lw3 = {uio_oe, ui_out, 8'h0, oled_n};
    wire [31:0]  lw4 = {16'h0, tx_rem, tx_sent};
    always @(posedge clk) if (cue_go)
        logmem[cue_n[3:0]] <= {32'h0, m7o, m6o, lw4, lw3, lw2, lw1, lw0};

    // ---------------------------------------------------------------- gamepad engine
    reg        gp_drv = 0, gl = 1, gc = 1, gd = 1;
    reg [3:0]  gst = 0;
    reg [4:0]  gbit = 0;
    reg [23:0] gfr = 0;
    reg [16:0] gcnt = 0;
    reg [31:0] gfc = 32'hFFFFFFFF;
    reg        gone_req = 0, gone_act = 0;
    wire [11:0] w0 = padw[24] ? padw[11:0] : 12'hFFF;
    wire [11:0] w1 = padw[25] ? padw[23:12] : 12'hFFF;
    wire [16:0] ghalf = gone_act ? gp_half1 : gp_half;
    always @(posedge clk) begin
        if (run_start) begin gst <= 0; gfc <= 32'hFFFFFFFF; gone_act <= 0; gone_req <= 0; gp_drv <= 0; gl <= 1; gc <= 1; gd <= 1; end
        else begin
            if (gfc != 32'hFFFFFFFF) gfc <= gfc + 1'b1;
            gp_drv <= gp_en | gone_act;
            case (gst)
            4'd0: if (gone_req || (gp_en && (gfc >= gp_frame))) begin
                      gone_act <= gone_req; gone_req <= 1'b0;
                      gbit <= gone_req ? 5'd11 : 5'd23;
                      gfr <= gone_req ? {12'h0, w0} : {w1, w0};
                      gl <= 0; gc <= 0; gfc <= 0; gst <= 4'd1;
                  end else if (!gp_en && !gone_act) begin gl <= 1; gc <= 1; gd <= 1; end
            4'd1: begin gd <= gfr[gbit]; gcnt <= ghalf - 1'b1; gst <= 4'd2; end
            4'd2: if (gcnt != 0) gcnt <= gcnt - 1'b1; else begin gc <= 1'b1; gcnt <= ghalf - 1'b1; gst <= 4'd3; end
            4'd3: if (gcnt != 0) gcnt <= gcnt - 1'b1; else begin
                      gc <= 1'b0;
                      if (gbit == 0) begin gst <= 4'd4; gd <= 1'b1; gcnt <= ghalf - 1'b1; end
                      else begin gbit <= gbit - 1'b1; gst <= 4'd1; end
                  end
            4'd4: if (gcnt != 0) gcnt <= gcnt - 1'b1; else begin gl <= 1'b1; gcnt <= ghalf - 1'b1; gst <= 4'd5; end
            4'd5: if (gcnt != 0) gcnt <= gcnt - 1'b1; else begin gl <= 1'b0; gst <= 4'd0; gone_act <= 1'b0; end
            default: gst <= 0;
            endcase
            if (cue_go && cB[19]) gone_req <= 1'b1;
        end
    end

    // ---------------------------------------------------------------- UART transmit into ui_in[3]
    reg        tx_line = 1'b1, tx_pat = 0, tx_add = 0, tx_add_pat = 0, po_tx = 0;
    reg [15:0] tx_c = 0;
    reg [3:0]  tx_b = 0;
    reg [8:0]  tx_sh = 9'h1FF;
    reg [7:0]  tx_fixed = 0, tx_v = 8'd3, tx_add_n = 0, tx_add_byte = 0;
    wire [7:0] tx_next = tx_pat ? (8'h20 + tx_v) : tx_fixed;
    wire       tx_fin = (tx_b == 10) && (tx_c == 0);
    always @(posedge clk) begin
        if (run_start) begin tx_rem <= 0; tx_sent <= 0; tx_v <= 8'd3; tx_line <= 1'b1; tx_b <= 0; end
        else begin
            if (tx_add | po_tx) begin
                tx_pat <= po_tx ? 1'b0 : tx_add_pat; tx_fixed <= po_tx ? 8'hA5 : tx_add_byte;
                tx_rem <= tx_rem + (po_tx ? 8'd1 : tx_add_n) - (tx_fin ? 8'd1 : 8'd0);
            end else if (tx_fin && tx_rem != 0) tx_rem <= tx_rem - 1'b1;
            if (tx_b == 0) begin
                if (tx_rem != 0 && !(cts_en && tx_pat && uo_out[5])) begin
                    tx_sh <= {1'b1, tx_next}; tx_line <= 1'b0; tx_b <= 1; tx_c <= bitclk - 1'b1;
                    tx_sent <= tx_sent + 1'b1;
                end
            end else if (tx_c != 0) tx_c <= tx_c - 1'b1;
            else begin
                tx_c <= bitclk - 1'b1;
                if (tx_b <= 9) begin tx_line <= tx_sh[0]; tx_sh <= {1'b1, tx_sh[8:1]}; tx_b <= tx_b + 1'b1; end
                else begin
                    tx_b <= 0; tx_line <= 1'b1;
                    if (tx_pat) tx_v <= (tx_v >= 8'd88) ? tx_v - 8'd88 : tx_v + 8'd7;
                end
            end
        end
    end

    // ---------------------------------------------------------------- the ui_in the SoC sees
    wire [7:0] forced = (ui_phys & ~fe) | (fv & fe);
    assign ui_out = {forced[7], gp_drv ? gd : forced[6], gp_drv ? gc : forced[5], gp_drv ? gl : forced[4],
                     ui_phys[3] & tx_line, forced[2:0]};          // ui_in[6] = DATA, [5] = CLOCK, [4] = LATCH

    // ---------------------------------------------------------------- force registers, holds, pin reset, power-off script
    reg [7:0]  pr_in = 0;
    reg [7:0]  pulse_cnt = 0;
    reg [2:0]  po_st = 0;                     // 0 idle, 1 wait for the hold, 2 watching, 3 done, 4 no power-off seen
    reg [15:0] po_cnt = 0;
    reg [5:0]  po_sub = 0;
    reg [15:0] hold_len = 0;
    reg [7:0]  w_re = 0, w_cut = 0, w_po = 0, w_odd = 0;
    reg [15:0] viol = 0;
    reg        hold_q = 0, po_counted = 0;
    reg [31:0] hts [0:7];             // timestamps of the first 8 hold windows
    reg [3:0]  hn = 0;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            fe <= 0; fv <= 0; cue_n <= 0; ts <= 0; arm_hold <= 0; pulse_cnt <= 0; act_rst_n <= 1'b1;
            po_st <= 0; po_cnt <= 0; po_sub <= 0; hold_len <= 0; w_re <= 0; w_cut <= 0; w_po <= 0; w_odd <= 0; viol <= 0;
            hold_q <= 0; po_counted <= 0; gp_en <= 0; po_tx <= 0; tx_add <= 0; hn <= 0;
        end else begin
            tx_add <= 1'b0; po_tx <= 1'b0;
            ts <= ts + 1'b1;
            if (run_start) begin
                ts <= 0; cue_n <= 0; arm_hold <= 0; po_st <= 0; po_cnt <= 0; hold_len <= 0;
                w_re <= 0; w_cut <= 0; w_po <= 0; w_odd <= 0; viol <= 0; hold_q <= 0; po_counted <= 0; pulse_cnt <= 0; hn <= 0;
            end
            if (pulse_cnt != 0) begin pulse_cnt <= pulse_cnt - 1'b1; act_rst_n <= 1'b0; end else act_rst_n <= 1'b1;
            // hold windows (tb_tt_um sw_st)
            if (hold_cond) begin
                hold_q <= 1'b1;
                if (!hold_q) begin if (hn < 4'd8) hts[hn[2:0]] <= ts; hn <= hn + 1'b1; end
                if (hold_len != 16'hFFFF) hold_len <= hold_len + 1'b1;
                if (uio_oe != 8'h00 || uo_out != 8'h39) viol <= viol + 1'b1;
                if (hold_len == 16'd199 && !po_counted) begin w_po <= w_po + 1'b1; po_counted <= 1'b1; end
            end else if (hold_q) begin
                hold_q <= 1'b0; hold_len <= 0; po_counted <= 1'b0;
                if (!soc_run_i) begin if (!po_counted) w_cut <= w_cut + 1'b1; end
                else if (hold_len == 16'd2) w_re <= w_re + 1'b1;
                else w_odd <= w_odd + 1'b1;
            end
            // pin reset into the next hold: the pulse starts at once (soc_rst_n is low while hold_fire)
            if (hold_fire) begin
                arm_hold <= 1'b0; pulse_cnt <= prn; act_rst_n <= 1'b0;
                fe <= fe | pr_in; fv <= fv | pr_in;
            end
            // power-off script
            case (po_st)
            3'd1: begin
                if (hold_cond) begin po_st <= 3'd2; po_cnt <= 0; po_sub <= 0; po_tx <= 1'b1; end
                else if (po_cnt == 16'd10000) po_st <= 3'd4;
                else po_cnt <= po_cnt + 1'b1;
            end
            3'd2: begin
                po_cnt <= po_cnt + 1'b1;
                if (po_sub == 6'd49) begin po_sub <= 0; fe[6:0] <= 7'h7F; fv[6:0] <= fv[6:0] + 7'd37; end
                else po_sub <= po_sub + 1'b1;
                if (po_cnt == 16'd4999) begin
                    po_st <= 3'd3; fe[7] <= 1'b1; fv[7] <= 1'b1; fv[2:0] <= 3'b000; pulse_cnt <= 8'd4; act_rst_n <= 1'b0;
                end
            end
            default: ;
            endcase
            // the cue
            if (cue_p) begin
                if (cue_in) begin
                    fe <= (fe | cA[31:24]) & ~cA[23:16];
                    fv <= (fv | cA[15:8]) & ~cA[7:0];
                    eh6 <= tD[cue_n[3:0]]; ep6 <= tE[cue_n[3:0]]; eh7 <= tF[cue_n[3:0]]; ep7 <= tG[cue_n[3:0]];
                    if (cB[16]) padw <= cC[25:0];
                    if (cB[17]) gp_en <= 1'b1;
                    if (cB[18]) gp_en <= 1'b0;
                    if (cB[20]) begin arm_hold <= 1'b1; pr_in <= cB[31:24]; end
                    if (cB[21]) begin po_st <= 3'd1; po_cnt <= 0; end
                    if (cB[22]) begin pulse_cnt <= prn; act_rst_n <= 1'b0; end
                    tx_add <= (cB[3:0] != 0); tx_add_pat <= (cB[3:0] == 4'd4);
                    tx_add_n <= (cB[3:0] == 4'd4) ? cB[15:8] : 8'd1;
                    tx_add_byte <= cB[3:0] == 4'd1 ? txbyte : cB[3:0] == 4'd2 ? last_val[7:0] : 8'h61 + cue_n;
                end
                cue_n <= (cue_n == 8'hFF) ? cue_n : cue_n + 1'b1;
            end
            // host writes
            if (we) case (addr)
                8'h00: if (wdata[0]) begin
                           fe <= 0; fv <= 0; gp_en <= 0; ts <= 0; cue_n <= 0; arm_hold <= 0; po_st <= 0;
                           w_re <= 0; w_cut <= 0; w_po <= 0; w_odd <= 0; viol <= 0; hold_len <= 0; hold_q <= 0; po_counted <= 0;
                       end
                8'h01: begin fe <= wdata[7:0]; fv <= wdata[15:8]; end
                8'h02: bitclk <= wdata[15:0];
                8'h03: begin txbyte <= wdata[7:0]; cts_en <= wdata[8]; end
                8'h04: gp_half <= wdata[16:0];
                8'h05: gp_frame <= wdata;
                8'h06: padw <= wdata[25:0];
                8'h07: gp_en <= wdata[0];
                8'h08: begin pulse_cnt <= wdata[7:0]; act_rst_n <= 1'b0; end
                8'h09: gp_half1 <= wdata[16:0];
                8'h0A: prn <= wdata[7:0];
                8'h18: logsel <= wdata[8:0];
                8'h1A: oled_sel <= wdata[6:0];
                8'h25: vsel <= wdata[4:0];
                8'h27: tsel <= wdata[4:0];
                default: ;
            endcase
        end
    end

    // ---------------------------------------------------------------- SSD1331 sniffer
    reg [8:0]  oled_mem [0:127];
    reg [3:0]  ob = 0;
    reg [6:0]  osh = 0;
    reg        osck_q = 0;
    always @(posedge clk) begin
        osck_q <= uo_out[3];
        if (run_start) begin oled_n <= 0; ob <= 0; end
        else if (uo_out[0]) ob <= 0;
        else if (uo_out[3] && !osck_q) begin
            osh <= {osh[5:0], uo_out[1]};
            if (ob == 4'd7) begin
                ob <= 0;
                if (oled_n < 8'd128) oled_mem[oled_n[6:0]] <= {uo_out[2], osh, uo_out[1]};
                if (oled_n != 8'hFF) oled_n <= oled_n + 1'b1;
            end else ob <= ob + 1'b1;
        end
    end

    // ---------------------------------------------------------------- host read
    wire [767:0] lrec = logmem[logsel[8:5]];
    always @* begin
        case (addr)
            8'h01: rdata = {16'h0, fv, fe};
            8'h02: rdata = {16'h0, bitclk};
            8'h10: rdata = {24'h0, cue_n};
            8'h11: rdata = last_val;
            8'h12: rdata = ts;
            8'h13: rdata = {w_re, w_cut, w_po, w_odd};
            8'h14: rdata = {viol, 8'h0, 1'b0, arm_hold, po_st, 3'b0};
            8'h15: rdata = {16'h0, tx_rem, tx_sent};
            8'h16: rdata = {ui_out, uio_oe, uo_out, ui_phys};
            8'h17: rdata = {24'h0, oled_n};
            8'h18: rdata = {23'h0, logsel};
            8'h19: rdata = lrec[32*logsel[4:0] +: 32];
            8'h1A: rdata = {25'h0, oled_sel};
            8'h1B: rdata = {23'h0, oled_mem[oled_sel]};
            8'h1C: rdata = 32'hBE7C0003;
            8'h20: rdata = {26'h0, nvals};
            8'h21: rdata = v2;
            8'h22: rdata = fin;
            8'h23: rdata = {30'h0, fin_seen, v2_seen};
            8'h24: rdata = {24'h0, ntext};
            8'h26: rdata = vals[vsel];
            8'h29: rdata = {28'h0, hn};
            8'h28: rdata = {text[{tsel, 2'b11}], text[{tsel, 2'b10}], text[{tsel, 2'b01}], text[{tsel, 2'b00}]};
            default: begin
                rdata = 32'h0;
                if (addr[7:3] == 5'h06) rdata = hts[addr[2:0]];                               // 0x30..0x37
                else if (addr[7:4] == 4'hC && addr[3:0] < 4'd9) rdata = m6o[32*addr[3:0] +: 32];   // live meters
                else if (addr[7:4] == 4'hD && addr[3:0] < 4'd9) rdata = m7o[32*addr[3:0] +: 32];
            end
        endcase
    end
endmodule

// period / high-time meter of one signal since the last clear, as tb/pin_meter.v (exact matches against eh / ep) plus min / max
// o: words 0 n_per, 1 per_ok, 2 n_pulse, 3 hi_ok, 4 n_hi, 5 pmin, 6 pmax, 7 hmin, 8 hmax
module bench_meter (
    input  wire        clk,
    input  wire        clr,
    input  wire        s,
    input  wire [31:0] eh, ep,
    output wire [9*32-1:0] o
);
    reg [31:0] n_per = 0, per_ok = 0, n_pulse = 0, hi_ok = 0, n_hi = 0, pmin = 32'hFFFFFF, pmax = 0, hmin = 32'hFFFFFF, hmax = 0;
    reg        s_q = 0, have = 0, hi_live = 0;
    reg [31:0] cp = 0, ch = 0;
    assign o = {hmax, hmin, pmax, pmin, n_hi, hi_ok, n_pulse, per_ok, n_per};
    always @(posedge clk) begin
        s_q <= s;
        if (clr) begin
            n_per <= 0; per_ok <= 0; n_pulse <= 0; hi_ok <= 0; n_hi <= 0; pmin <= 32'hFFFFFF; pmax <= 0; hmin <= 32'hFFFFFF; hmax <= 0;
            have <= 0; cp <= 0; ch <= 0; hi_live <= 0;
        end else begin
            if (cp != 32'hFFFFFFFF) cp <= cp + 1'b1;
            if (s) begin
                if (n_hi != 32'hFFFFFFFF) n_hi <= n_hi + 1'b1;
                if (!s_q) begin
                    ch <= 32'd1; hi_live <= 1'b1; cp <= 0; have <= 1'b1;
                    if (have) begin
                        n_per <= n_per + 1'b1;
                        if (cp + 1'b1 == ep) per_ok <= per_ok + 1'b1;
                        if (cp + 1'b1 < pmin) pmin <= cp + 1'b1;
                        if (cp + 1'b1 > pmax) pmax <= cp + 1'b1;
                    end
                end else if (ch != 32'hFFFFFFFF) ch <= ch + 1'b1;
            end else if (s_q && hi_live) begin
                hi_live <= 1'b0; n_pulse <= n_pulse + 1'b1;
                if (ch == eh) hi_ok <= hi_ok + 1'b1;
                if (ch < hmin) hmin <= ch;
                if (ch > hmax) hmax <= ch;
            end
        end
    end
endmodule
