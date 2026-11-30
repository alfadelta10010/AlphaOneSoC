// USB-UART -> QSPI Pmod flash bridge. Outside the SoC. While it owns the bus the SoC is held in reset
// (own = 1); the wrapper releases every uio pin during reset, so the bridge can drive them.
//
// Entry: the host sends the 6 bytes A5 5A 41 52 54 59 ("\xA5\x5AARTY") at BR baud (921600, 8N1, divisor
// BR_DIV from CLK_HZ). The bridge answers 'B' (0x42). A running SoC never sends those bytes; the
// matcher restarts on any other byte or on a framing error, so a program that does not read the UART
// is unaffected. The RESET button (rst_n low) always leaves bridge mode.
// Commands (own = 1):
//   'T' nh nl d0..d(n-1)   one SPI transaction, mode 0: CS0 low, n bytes shifted out (MSB first) while n
//                          bytes are shifted in; each response byte goes back as it is received; CS0 high
//                          after the last. n = nh*256+nl (1..65535; 0 is ignored).
//   'W' a d0 d1 d2 d3      BENCH only: write the 32-bit (little endian) bench register a, answer 'w'
//   'R' a                  BENCH only: answer the 4 bytes (LE) of bench register a
//   'X'                    answer 'x', release the bus (pins hi-Z, CS# pulled up: PULLUP on jb[0] and the Pmod's), SoC reset
//                          is released by arty_top (65536-clock stretch).
//   anything else          answer '?'.
// Pins (uio index): 0 CS0 (flash), 1 MOSI (SD0), 2 MISO (SD1, input), 3 SCK, 4 WP# (SD2) = 1, 5 HOLD# (SD3) = 1,
// 6 and 7 PSRAM chip selects = 1. SCK = clk / (2 * SPI_HALF).
module flash_bridge #(
    parameter CLK_HZ    = 52631578,
    parameter BAUD      = 921600,
    parameter SPI_HALF  = 4,
    parameter REL_BIT   = 21,       // 'X' keeps the SoC in reset 2^REL_BIT clocks (a sim bench shortens it)
    parameter BENCH     = 0         // 1: 'W' / 'R' reach the bench actor's registers (rtl/bench_actor.v)
) (
    input  wire       clk,
    input  wire       rst_n,        // async low: ck_rst & locked
    input  wire       rx,           // from the host (idle high), async
    output wire       tx,           // to the host (idle high)
    output reg        own,          // 1 = bridge owns the flash bus, SoC held in reset
    output wire [7:0] uio_o,
    output wire [7:0] uio_oe,
    input  wire       miso,
    input  wire [735:0] stat,         // debug counters of the SoC run, sent by 'S'
    output reg        reg_we,         // BENCH: register write strobe (1 clock)
    output wire [7:0] reg_addr,
    output wire [31:0] reg_wdata,
    input  wire [31:0] reg_rdata
);
    localparam integer BR_DIV = (CLK_HZ + BAUD / 2) / BAUD;
    localparam [47:0] MAGIC = 48'hA55A_4152_5459;

    // ---- UART RX
    reg [1:0] rx_s;
    always @(posedge clk) rx_s <= {rx_s[0], rx};
    reg [15:0] rx_cnt;
    reg [3:0]  rx_bit;                // 0 = idle
    reg [7:0]  rx_sh;
    reg        rx_vld, rx_ferr;
    reg [7:0]  rx_dat;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin rx_bit <= 0; rx_cnt <= 0; rx_vld <= 0; rx_ferr <= 0; rx_sh <= 0; rx_dat <= 0; end
        else begin
            rx_vld <= 1'b0; rx_ferr <= 1'b0;
            if (rx_bit == 0) begin
                if (!rx_s[1]) begin rx_bit <= 1; rx_cnt <= BR_DIV / 2; end    // start edge: sample mid start bit
            end else if (rx_cnt != 0) rx_cnt <= rx_cnt - 1'b1;
            else begin
                rx_cnt <= BR_DIV - 1;
                if (rx_bit == 1) begin
                    if (rx_s[1]) rx_bit <= 0;                                  // false start
                    else rx_bit <= 2;
                end else if (rx_bit <= 9) begin                                // data bits 0..7
                    rx_sh <= {rx_s[1], rx_sh[7:1]}; rx_bit <= rx_bit + 1'b1;
                end else begin                                                 // stop bit
                    rx_bit <= 0;
                    if (rx_s[1]) begin rx_vld <= 1'b1; rx_dat <= rx_sh; end else rx_ferr <= 1'b1;
                end
            end
        end
    end

    // ---- UART TX with a 4-byte FIFO
    reg [7:0] fifo [0:3];
    reg [2:0] f_wr, f_rd;
    wire      f_empty = (f_wr == f_rd);
    wire      f_full  = (f_wr[1:0] == f_rd[1:0]) && (f_wr[2] != f_rd[2]);
    reg [15:0] tx_cnt;
    reg [3:0]  tx_bit;                // 0 = idle
    reg [9:0]  tx_sh;
    reg        tx_d0;
    reg        tx_r;
    assign tx = tx_r;
    reg       push; reg [7:0] push_d;
    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin f_wr <= 0; f_rd <= 0; tx_bit <= 0; tx_cnt <= 0; tx_r <= 1'b1; tx_sh <= 10'h3FF; tx_d0 <= 1'b1; end
        else begin
            if (push && !f_full) begin fifo[f_wr[1:0]] <= push_d; f_wr <= f_wr + 1'b1; end
            if (tx_bit == 0) begin
                if (!f_empty) begin                          // frame {stop, data, start}: the start bit goes out now
                    tx_r <= 1'b0; tx_sh <= {1'b1, 1'b1, fifo[f_rd[1:0]][7:1]}; tx_d0 <= fifo[f_rd[1:0]][0];
                    f_rd <= f_rd + 1'b1; tx_bit <= 1; tx_cnt <= BR_DIV - 1;
                end
            end else if (tx_cnt != 0) tx_cnt <= tx_cnt - 1'b1;
            else begin
                tx_cnt <= BR_DIV - 1;
                if (tx_bit == 1) begin tx_r <= tx_d0; tx_bit <= 2; end                 // data bit 0
                else if (tx_bit <= 8) begin tx_r <= tx_sh[0]; tx_sh <= {1'b1, tx_sh[9:1]}; tx_bit <= tx_bit + 1'b1; end   // bits 1..7
                else if (tx_bit == 9) begin tx_r <= 1'b1; tx_bit <= 10; end            // stop bit
                else tx_bit <= 0;
            end
        end
    end
    wire tx_idle = f_empty && tx_bit == 0;

    // ---- command engine
    localparam S_IDLE = 0, S_CMD = 1, S_LH = 2, S_LL = 3, S_CSLO = 4, S_BYTE = 5, S_SHIFT = 6, S_CSHI = 7,
               S_EXIT = 8, S_ENT = 9, S_STAT = 10, S_WA = 11, S_WD = 12, S_WG = 13, S_RA = 14, S_RD = 15;
    reg [3:0]  st;
    reg [7:0]  areg;
    reg [31:0] wd;
    reg [1:0]  wcnt;
    assign reg_addr = areg;
    assign reg_wdata = wd;
    reg [47:0] mseq;                  // last 6 bytes received while idle
    reg [15:0] n;
    reg [7:0]  len_h, sh_o, sh_i;
    reg [2:0]  bitn;
    reg        ph;
    reg [5:0]  dly;
    reg        cs_n, sck, mosi, drive, miso_s;
    reg [6:0]  sidx;
    reg [REL_BIT:0] rel_dly;            // 'X': keep the SoC in reset 2^21 clocks (40 ms) after the answer so the host can switch to the SoC's baud
    always @(posedge clk) miso_s <= miso;

    always @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            st <= S_IDLE; mseq <= 0; own <= 0; cs_n <= 1; sck <= 0; mosi <= 0; drive <= 0; push <= 0; push_d <= 0;
            rel_dly <= 0; n <= 0; len_h <= 0; sh_o <= 0; sh_i <= 0; bitn <= 0; ph <= 0; dly <= 0;
            areg <= 0; wd <= 0; wcnt <= 0; reg_we <= 0;
        end else begin
            push <= 1'b0; reg_we <= 1'b0;
            case (st)
            S_IDLE: begin
                if (rx_ferr) mseq <= 0;
                else if (rx_vld) begin
                    mseq <= {mseq[39:0], rx_dat};
                    if ({mseq[39:0], rx_dat} == MAGIC) begin own <= 1'b1; st <= S_ENT; dly <= 6'd40; end
                end
            end
            S_ENT: begin                          // the SoC's reset has propagated (async); take the pins
                if (dly != 0) dly <= dly - 1'b1;
                else begin drive <= 1'b1; cs_n <= 1'b1; sck <= 1'b0; mosi <= 1'b0; push <= 1'b1; push_d <= 8'h42; st <= S_CMD; end
            end
            S_CMD: if (rx_vld) begin
                case (rx_dat)
                    8'h54: st <= S_LH;                                            // 'T'
                    8'h53: begin sidx <= 0; st <= S_STAT; end                      // 'S': 92 status bytes
                    8'h57: if (BENCH) st <= S_WA; else begin push <= 1'b1; push_d <= 8'h3F; end   // 'W'
                    8'h52: if (BENCH) st <= S_RA; else begin push <= 1'b1; push_d <= 8'h3F; end   // 'R'
                    8'h58: begin push <= 1'b1; push_d <= 8'h78; st <= S_EXIT; end // 'X'
                    default: begin push <= 1'b1; push_d <= 8'h3F; end
                endcase
            end
            S_WA: if (rx_vld) begin areg <= rx_dat; wcnt <= 0; st <= S_WD; end
            S_WD: if (rx_vld) begin
                wd <= {rx_dat, wd[31:8]}; wcnt <= wcnt + 1'b1;
                if (wcnt == 2'd3) st <= S_WG;
            end
            S_WG: begin reg_we <= 1'b1; push <= 1'b1; push_d <= 8'h77; st <= S_CMD; end   // 'w'
            S_RA: if (rx_vld) begin areg <= rx_dat; sidx <= 0; st <= S_RD; end
            S_RD: if (!push && (f_wr - f_rd) < 3'd3) begin
                push <= 1'b1; push_d <= reg_rdata[8*sidx[1:0] +: 8]; sidx <= sidx + 1'b1;
                if (sidx[1:0] == 2'd3) st <= S_CMD;
            end
            S_LH: if (rx_vld) begin len_h <= rx_dat; st <= S_LL; end
            S_LL: if (rx_vld) begin
                n <= {len_h, rx_dat};
                if ({len_h, rx_dat} == 16'd0) st <= S_CMD;
                else begin cs_n <= 1'b0; dly <= 6'd8; st <= S_CSLO; end
            end
            S_CSLO: if (dly != 0) dly <= dly - 1'b1; else st <= S_BYTE;
            S_BYTE: if (rx_vld) begin
                sh_o <= rx_dat; mosi <= rx_dat[7]; bitn <= 0; ph <= 1'b0; dly <= SPI_HALF - 1; st <= S_SHIFT;
            end
            S_SHIFT: begin
                if (dly != 0) dly <= dly - 1'b1;
                else if (!ph) begin                                    // low half over: rising edge
                    sck <= 1'b1; ph <= 1'b1; dly <= SPI_HALF - 1;
                end else begin                                         // high half over: falling edge, sample
                    sck <= 1'b0; ph <= 1'b0; dly <= SPI_HALF - 1;
                    sh_i <= {sh_i[6:0], miso_s};
                    if (bitn == 3'd7) begin
                        push <= 1'b1; push_d <= {sh_i[6:0], miso_s}; n <= n - 1'b1;
                        if (n == 16'd1) begin dly <= 6'd8; st <= S_CSHI; end else st <= S_BYTE;
                    end else begin
                        bitn <= bitn + 1'b1; sh_o <= {sh_o[6:0], 1'b0}; mosi <= sh_o[6];
                    end
                end
            end
            S_STAT: if (!push && (f_wr - f_rd) < 3'd3) begin
                push <= 1'b1; push_d <= stat[8*sidx +: 8]; sidx <= sidx + 1'b1;
                if (sidx == 7'd91) st <= S_CMD;
            end
            S_CSHI: if (dly != 0) dly <= dly - 1'b1; else begin cs_n <= 1'b1; st <= S_CMD; end
            S_EXIT: if (tx_idle && !push) begin
                drive <= 1'b0;
                if (rel_dly[REL_BIT]) begin own <= 1'b0; mseq <= 0; st <= S_IDLE; rel_dly <= 0; end else rel_dly <= rel_dly + 1'b1;
            end
            default: st <= S_IDLE;
            endcase
        end
    end
    assign uio_o  = {1'b1, 1'b1, 1'b1, 1'b1, sck, 1'b1, mosi, cs_n};
    assign uio_oe = {8{drive}} & 8'b1111_1011;
endmodule
