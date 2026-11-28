// Smoke bench of the bench actor (BENCH=1): arty_top + the repo's QSPI Pmod model + RP2350 UART model, a Set 2 program
// (tests/soc with -DMB_UART) as the flash image. The host side runs the same protocol as tools/bench.py: bridge entry,
// 'W' register writes from a text file (+CFG=<file>, lines "addr value" in hex), 'X', then the run. At the end the
// bench reads three registers back over the bridge ('R') and prints the actor's log.
//   +FLASH_FILE=<hex>  +CFG=<file>  +MAXCYC=<cycles>  +PROG=<name>   (-DF_HZ=52631579)
// Result lines: "BENCH FINISH <word>" (the program's FINISH frame), "BENCH CUE n ...", "BENCH DONE".
`timescale 1ns / 1ps
`ifndef F_HZ
`define F_HZ 52631579
`endif
module tb_bench;
    localparam real    TCLK = 1.0e9 / `F_HZ;
    localparam integer DIV  = (`F_HZ + 8 * 115200) / (16 * 115200);
    reg clk = 1'b0;
    always #(TCLK / 2.0) clk = ~clk;
    reg ck_rst = 1'b0;
    integer cyc = 0;
    always @(posedge clk) cyc <= cyc + 1;

    wire       uart_to_soc, uart_from_soc;
    wire [7:0] ja = 8'b0000_1000;
    wire [3:0] led;
    wire [7:0] uo_out;
    tri  [7:0] uio;
    reg        host_tx = 1'b1;                       // host -> bridge (921600) and, after release, host -> SoC
    arty_top #(.BENCH(1), .REL_BIT(8)) dut     // REL_BIT: sim only, the 40 ms of 'X' shortened (the board keeps 21)
        (.CLK100MHZ(clk), .ck_rst(ck_rst), .sw(4'b0), .led(led), .ja(ja), .jb(uio), .jc(uo_out),
                               .uart_txd_in(host_tx), .uart_rxd_out(uart_from_soc));

    reg armed = 1'b0;
    wire [2:0] cs_pin_raw = {uio[7] === 1'bz ? 1'b1 : uio[7], uio[6] === 1'bz ? 1'b1 : uio[6], uio[0] === 1'bz ? 1'b1 : uio[0]};
    wire [2:0] cs_pin = armed ? cs_pin_raw : 3'b111;
    wire [7:0] oe = dut.uio_oe;
    wire [3:0] sd_pin = {uio[5], uio[4], uio[2], uio[1]};
    wire [3:0] sd_oe  = {oe[5], oe[4], oe[2], oe[1]};
    wire [3:0] host_io = {sd_oe[3] ? sd_pin[3] : 1'bx, sd_oe[2] ? sd_pin[2] : 1'bx,
                          sd_oe[1] ? sd_pin[1] : 1'bx, sd_oe[0] ? sd_pin[0] : 1'bx};
    wire [3:0] pmod_io;
    wire       pmod_oe;
    assign uio[1] = pmod_oe ? pmod_io[0] : 1'bz;
    assign uio[2] = pmod_oe ? pmod_io[1] : 1'bz;
    assign uio[4] = pmod_oe ? pmod_io[2] : 1'bz;
    assign uio[5] = pmod_oe ? pmod_io[3] : 1'bz;
    pullup (uio[0]); pullup (uio[6]); pullup (uio[7]);
    qspi_pmod_model pmod (
        .host_sck(uio[3]), .host_cs_n(cs_pin), .host_ctl_oe(armed & oe[3]),
        .host_io(host_io), .host_oe(&sd_oe), .dev_io(pmod_io), .dev_oe(pmod_oe));

    // host side (921600 baud to the bridge)
    localparam real BIT = 1083.33;
    reg [7:0] rxq [0:4095];
    integer rx_n = 0, rx_rd = 0;
    reg [7:0] rs;
    integer rk;
    always @(negedge uart_from_soc) if (!armed || 1'b1) begin
        if (dut.own) begin
            #(BIT * 1.5);
            for (rk = 0; rk < 8; rk = rk + 1) begin rs = {uart_from_soc, rs[7:1]}; #(BIT); end
            rxq[rx_n % 4096] = rs; rx_n = rx_n + 1;
            #(BIT * 0.3);
        end
    end
    task send_byte(input [7:0] b);
        integer k;
        begin
            host_tx = 1'b0; #(BIT);
            for (k = 0; k < 8; k = k + 1) begin host_tx = b[k]; #(BIT); end
            host_tx = 1'b1; #(BIT);
        end
    endtask
    task magic;
        begin send_byte(8'hA5); send_byte(8'h5A); send_byte(8'h41); send_byte(8'h52); send_byte(8'h54); send_byte(8'h59); end
    endtask
    task wait_rx(input integer n);
        integer t;
        begin t = 0; while (rx_n - rx_rd < n && t < 2000) begin #1000; t = t + 1; end
              if (rx_n - rx_rd < n) $display("BENCH FAIL: bridge answered %0d of %0d bytes", rx_n - rx_rd, n); end
    endtask
    task wreg(input [7:0] a, input [31:0] v);
        begin send_byte("W"); send_byte(a); send_byte(v[7:0]); send_byte(v[15:8]); send_byte(v[23:16]); send_byte(v[31:24]);
              wait_rx(1); if (rxq[rx_rd % 4096] !== "w") $display("BENCH FAIL: W %h answered %h", a, rxq[rx_rd % 4096]); rx_rd = rx_rd + 1; end
    endtask
    reg [31:0] rr;
    task rreg(input [7:0] a);
        begin send_byte("R"); send_byte(a); wait_rx(4);
              rr = {rxq[(rx_rd + 3) % 4096], rxq[(rx_rd + 2) % 4096], rxq[(rx_rd + 1) % 4096], rxq[rx_rd % 4096]}; rx_rd = rx_rd + 4; end
    endtask

    always @(posedge clk) if ($test$plusargs("WEDBG") && dut.br_we) $display("WE addr=%h data=%h", dut.br_addr, dut.br_wdata);
    reg [31:0] fin_word;
    reg        fin_seen = 1'b0;
    integer fd, r, maxcyc;
    string cfgpath;
    reg [31:0] ca, cv;
    integer    i, w;
    initial begin
        if (!$value$plusargs("MAXCYC=%d", maxcyc)) maxcyc = 20_000_000;
        #200 ck_rst = 1'b1;
        #(30 * 1000);
        magic; wait_rx(1);
        if (rxq[rx_rd % 4096] !== "B") $display("BENCH FAIL: no B (%h)", rxq[rx_rd % 4096]);
        rx_rd = rx_rd + 1;
        if (!$value$plusargs("CFG=%s", cfgpath)) begin $display("BENCH FAIL: no +CFG"); $finish; end
        fd = $fopen(cfgpath, "r");
        wreg(8'h00, 1);
        if (fd == 0) $display("BENCH FAIL: cannot open the +CFG file");
        r = $fscanf(fd, "%h %h", ca, cv);
        while (r == 2) begin
            wreg(ca[7:0], cv);
            r = $fscanf(fd, "%h %h", ca, cv);
        end
        $fclose(fd);
        rreg(8'h1C); $display("BENCH ID %h", rr);
        rreg(8'h02); $display("BENCH BITCLK %0d", rr);
        send_byte("X"); wait_rx(1); rx_rd = rx_rd + 1;
        wait (dut.own === 1'b0);
        wait (dut.rst_n_r === 1'b1);
        repeat (2) @(posedge clk);
        armed = 1'b1;
    end
    // the program's FINISH frame, as the actor decoded it
    always @(posedge clk) if (dut.BA.act.fin_seen) begin fin_word = dut.BA.act.fin; fin_seen = 1'b1; end
    initial begin
        wait (fin_seen);
        repeat (2000) @(posedge clk);
        $display("BENCH FINISH %h at cycle %0d", fin_word, cyc);
        rr = dut.BA.act.cue_n; $display("BENCH CUES %0d", rr);
        for (i = 0; i < 16 && i < dut.BA.act.cue_n; i = i + 1) begin
            $write("BENCH CUE %0d", i);
            for (w = 0; w < 23; w = w + 1) $write(" %h", dut.BA.act.logmem[i][32*w +: 32]);
            $write("\n");
        end
        $write("BENCH VALS"); for (i = 0; i < dut.BA.act.nvals && i < 32; i = i + 1) $write(" %h", dut.BA.act.vals[i]); $write("\n");
        $write("BENCH TEXT"); for (i = 0; i < dut.BA.act.ntext && i < 128; i = i + 1) $write(" %h", dut.BA.act.text[i]); $write("\n");
        $write("BENCH HTS %0d", dut.BA.act.hn); for (i = 0; i < dut.BA.act.hn && i < 8; i = i + 1) $write(" %0d", dut.BA.act.hts[i]); $write("\n");
        $write("BENCH OLED"); for (i = 0; i < dut.BA.act.oled_n && i < 128; i = i + 1) $write(" %h", dut.BA.act.oled_mem[i]); $write("\n");
        $write("BENCH LIVE6"); for (i = 0; i < 9; i = i + 1) $write(" %0d", dut.BA.act.m6o[32*i +: 32]); $write("\n");
        $write("BENCH LIVE7"); for (i = 0; i < 9; i = i + 1) $write(" %0d", dut.BA.act.m7o[32*i +: 32]); $write("\n");
        $display("BENCH TX rem=%0d sent=%0d", dut.BA.act.tx_rem, dut.BA.act.tx_sent);
        $display("BENCH HOLDS re=%0d cut=%0d po=%0d odd=%0d viol=%0d po_st=%0d oled=%0d", dut.BA.act.w_re, dut.BA.act.w_cut,
                 dut.BA.act.w_po, dut.BA.act.w_odd, dut.BA.act.viol, dut.BA.act.po_st, dut.BA.act.oled_n);
        $display("BENCH DONE");
        $finish;
    end
    always @(posedge clk) if (cyc >= maxcyc) begin $display("BENCH TIMEOUT cycles=%0d cues=%0d fin=%0d", cyc, dut.BA.act.cue_n, fin_seen); $finish; end
endmodule
