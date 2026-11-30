// Bench of the flash bridge through the whole arty_top (SIM: no MMCM) with a SPI-mode flash stub on JB.
//   default       self-checking: entry magic, near-miss sequences, JEDEC, erase, program, read back,
//                 unknown command, exit, and the 65536-clock reset stretch after the exit.
//   +STDIN        the host side is driven from stdin (tools/flash.py --sim): lines
//                 "TX n b0 .. bn-1" (host bytes, hex)   "RX n" (wait for n bytes from the bridge, print "R b0 ...")
//                 "CLK" (print the SoC reset / own state)   "QUIT"
`timescale 1ns / 1ps
module tb_bridge;
    reg  clk = 1'b0;
    always #9.5 clk = ~clk;                       // 52.63 MHz
    reg  ck_rst = 1'b0;
    reg  uart_in = 1'b1;
    wire uart_out;
    tri  [7:0] jb;
    wire [7:0] jc;
    wire [7:0] ja = 8'b0000_1000;
    wire [3:0] led;

    arty_top dut (.CLK100MHZ(clk), .ck_rst(ck_rst), .sw(4'b0), .led(led), .ja(ja), .jb(jb), .jc(jc),
                  .uart_txd_in(uart_in), .uart_rxd_out(uart_out));

    pullup (jb[0]); pullup (jb[1]); pullup (jb[2]); pullup (jb[4]); pullup (jb[5]); pullup (jb[6]); pullup (jb[7]);
    wire fl_miso;
    spi_flash_stub flash (.sck(jb[3]), .cs_n(jb[0]), .mosi(jb[1]), .miso(fl_miso));
    assign jb[2] = (jb[0] === 1'b0) ? fl_miso : 1'bz;

    // host UART: 923077 baud (what an FTDI makes of 921600)
    localparam real BIT = 1083.33;
    task send_byte(input [7:0] b);
        integer k;
        begin
            uart_in = 1'b0; #(BIT);
            for (k = 0; k < 8; k = k + 1) begin uart_in = b[k]; #(BIT); end
            uart_in = 1'b1; #(BIT);
        end
    endtask
    // bridge -> host monitor
    reg [7:0] rxq [0:65535];
    integer   rx_n = 0, rx_rd = 0, ferr = 0;
    reg [7:0] rs;
    integer   rk;
    initial begin
        forever begin
            @(negedge uart_out);
            if (uart_out === 1'b0) begin
                #(BIT * 1.5);
                for (rk = 0; rk < 8; rk = rk + 1) begin rs = {uart_out, rs[7:1]}; #(BIT); end
                if (uart_out !== 1'b1) ferr = ferr + 1;
                rxq[rx_n % 65536] = rs; rx_n = rx_n + 1;
                #(BIT * 0.3);
            end
        end
    end
    // clock count of the reset stretch
    integer stretch = 0, since = 0;
    reg     rst_prev = 1'b0, counting = 1'b0;
    always @(posedge clk) begin
        if (counting) since = since + 1;
        if (dut.rst_n_r && !rst_prev && counting) begin stretch = since; counting = 1'b0; end
        rst_prev = dut.rst_n_r;
    end
    always @(negedge dut.own) begin since = 0; counting = 1'b1; end

    integer errs = 0;
    task expect_n(input integer n, input [8*16-1:0] what);
        integer t;
        begin
            t = 0;
            while (rx_n - rx_rd < n && t < 3000) begin #1000; t = t + 1; end
            if (rx_n - rx_rd < n) begin errs = errs + 1; $display("FAIL %0s: timeout, got %0d of %0d", what, rx_n - rx_rd, n); end
        end
    endtask
    task chk_resp(input [8*16-1:0] what, input [7:0] want);
        begin
            if (rxq[rx_rd % 65536] !== want) begin
                errs = errs + 1; $display("FAIL %0s: got %h want %h", what, rxq[rx_rd % 65536], want);
            end
            rx_rd = rx_rd + 1;
        end
    endtask
    task magic;
        begin send_byte(8'hA5); send_byte(8'h5A); send_byte(8'h41); send_byte(8'h52); send_byte(8'h54); send_byte(8'h59); end
    endtask
    task txn(input integer n);       // header of a transaction; the caller sends n bytes
        begin send_byte("T"); send_byte(n >> 8); send_byte(n & 255); end
    endtask
    integer i;
    reg [7:0] pg [0:255];

    // ---- stdin driver
    integer fd, r, nn, bi;
    reg [8*8-1:0] w;
    reg [7:0] hb;
    initial if ($test$plusargs("STDIN")) begin : STDIN
        #200; ck_rst = 1'b1;
        fd = $fopen("/dev/stdin", "r");
        forever begin
            r = $fscanf(fd, "%s", w);
            if (r != 1 || w == "QUIT") begin $display("Q since_stretch=%0d errs=%0d ferr=%0d", stretch, errs, ferr); $fflush(); $finish; end
            else if (w == "TX") begin
                r = $fscanf(fd, "%d", nn);
                for (bi = 0; bi < nn; bi = bi + 1) begin r = $fscanf(fd, "%h", hb); send_byte(hb); end
            end else if (w == "RX") begin
                r = $fscanf(fd, "%d", nn);
                expect_n(nn, "stdin RX");
                $write("R");
                for (bi = 0; bi < nn; bi = bi + 1) begin $write(" %0h", rxq[rx_rd % 65536]); rx_rd = rx_rd + 1; end
                $write("\n"); $fflush();
            end else if (w == "STAT") begin
                $display("S own=%0d rst_n=%0d stretch=%0d", dut.own, dut.rst_n_r, stretch); $fflush();
            end
        end
    end

    // ---- self-checking sequence
    initial if (!$test$plusargs("STDIN")) begin : SELF
        #200; ck_rst = 1'b1;
        #(20 * 1000);
        // near misses must not enter bridge mode
        send_byte(8'hA5); send_byte(8'h5A); send_byte(8'h41); send_byte(8'h52); send_byte(8'h54); send_byte(8'h58);
        send_byte(8'hA5); send_byte(8'hA5); send_byte(8'h5A); send_byte(8'h41); send_byte(8'h52); send_byte(8'h54);
        #(50 * 1000);
        if (dut.own !== 1'b0 || rx_n != 0) begin errs = errs + 1; $display("FAIL near-miss entered bridge mode"); end
        $display("step entry"); // entry
        magic; expect_n(1, "entry"); chk_resp("entry B", "B");
        if (dut.own !== 1'b1 || dut.rst_n_r !== 1'b0) begin errs = errs + 1; $display("FAIL SoC not held in reset"); end
        if (jb[7:4] !== 4'b1111) begin errs = errs + 1; $display("FAIL WP/HOLD/CS1/CS2 not high: %b", jb); end
        // unknown command
        send_byte("Z"); expect_n(1, "unknown"); chk_resp("unknown ?", "?");
        send_byte("S"); expect_n(92, "status"); rx_rd = rx_rd + 92;      // the run monitor
        $display("step jedec");
        txn(4); send_byte(8'h9F); send_byte(0); send_byte(0); send_byte(0); expect_n(4, "jedec");
        rx_rd = rx_rd + 1; chk_resp("jedec ef", 8'hEF); chk_resp("jedec 70", 8'h70); chk_resp("jedec 18", 8'h18);
        $display("step erase");
        // write enable, erase sector 0x001000, poll
        txn(1); send_byte(8'h06); expect_n(1, "wren"); rx_rd = rx_rd + 1;
        txn(4); send_byte(8'h20); send_byte(0); send_byte(8'h10); send_byte(0); expect_n(4, "erase"); rx_rd = rx_rd + 4;
        for (i = 0; i < 20; i = i + 1) begin
            txn(2); send_byte(8'h05); send_byte(0); expect_n(2, "rdsr"); rx_rd = rx_rd + 1;
            if (rxq[rx_rd % 65536][0] === 1'b0) i = 100;
            rx_rd = rx_rd + 1;
        end
        if (i != 101 && i != 100) begin errs = errs + 1; $display("FAIL erase never completed"); end
        if (flash.n_erase != 1) begin errs = errs + 1; $display("FAIL erase count %0d", flash.n_erase); end
        $display("step program");
        // page program: 256 bytes at 0x001000
        for (i = 0; i < 256; i = i + 1) pg[i] = i * 7 + 3;
        txn(1); send_byte(8'h06); expect_n(1, "wren2"); rx_rd = rx_rd + 1;
        txn(260); send_byte(8'h02); send_byte(0); send_byte(8'h10); send_byte(0);
        for (i = 0; i < 256; i = i + 1) send_byte(pg[i]);
        expect_n(260, "program"); rx_rd = rx_rd + 260;
        for (i = 0; i < 20; i = i + 1) begin
            txn(2); send_byte(8'h05); send_byte(0); expect_n(2, "rdsr2"); rx_rd = rx_rd + 1;
            if (rxq[rx_rd % 65536][0] === 1'b0) i = 100;
            rx_rd = rx_rd + 1;
        end
        $display("step readback");
        // read back 256 bytes with 03
        txn(260); send_byte(8'h03); send_byte(0); send_byte(8'h10); send_byte(0);
        for (i = 0; i < 256; i = i + 1) send_byte(0);
        expect_n(260, "readback"); rx_rd = rx_rd + 4;
        for (i = 0; i < 256; i = i + 1) begin
            if (rxq[rx_rd % 65536] !== pg[i]) begin errs = errs + 1; if (errs < 8) $display("FAIL readback[%0d] %h want %h", i, rxq[rx_rd % 65536], pg[i]); end
            rx_rd = rx_rd + 1;
        end
        $display("step exit");
        send_byte("X"); expect_n(1, "exit"); chk_resp("exit x", "x");
        wait (dut.own === 1'b0);
        #(20 * 1000);
        if (dut.own !== 1'b0) begin errs = errs + 1; $display("FAIL own still set after X"); end
        if (jb[3] !== 1'bz && dut.soc.uio_oe[3] === 1'b0) begin errs = errs + 1; $display("FAIL bridge still drives SCK"); end
        // the reset stretch: SoC released 65536 clocks (+ the sync stages) after the exit
        wait (dut.rst_n_r === 1'b1);
        #(50 * 1000);
        $display("reset stretch after exit: %0d clocks (own fall to rst_n)", stretch);
        if (stretch < 65536 || stretch > 65536 + 4) begin errs = errs + 1; $display("FAIL stretch"); end
        if (ferr != 0) begin errs = errs + 1; $display("FAIL %0d UART framing errors", ferr); end
        if (errs == 0) $display("tb_bridge PASS"); else $display("tb_bridge FAIL errs=%0d", errs);
        $finish;
    end
    initial begin #(900_000_000); $display("tb_bridge TIMEOUT"); $finish; end
endmodule
