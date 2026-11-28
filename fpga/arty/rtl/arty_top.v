// The AlphaOne SoC tapeout wrapper (tt_um_alfadelta10010_alphaone_soc, byte-exact from the pin) on the
// Digilent Arty A7. Pins as LISA's port, with JB and JC swapped (the TT QSPI Pmod sits on JB):
//   JA  ui_in    pulled down; straps ui_in[0] = ja[0] | sw[0] (qspi_rd_late), ui_in[2] = ja[2] | sw[1] (no stream);
//                ui_in[3] (UART rx) = ja[3] & uart_txd_in (a UART idles high, JA pin 4 pulled up)
//   JB  uio      tristate, per-bit enable = uio_oe: the QSPI Pmod (pins 1-4 = uio[0..3], 7-10 = uio[4..7])
//   JC  uo_out
//   USB-UART: uo_out[4] (TX) -> uart_rxd_out, host TX -> uart_txd_in. LEDs LD4 locked, LD5 in reset,
//   LD6 TX, LD7 RX.
// Clock: MMCM, 100 MHz * 10 / CLK_DIVIDE (19 = 52.63 MHz, the shipped 19 ns clock).
// Reset: rst_n to the wrapper = ck_rst & locked & ~bridge_own, asynchronous assert, released 65536
// clocks after all three allow it (the wrapper needs clock edges after release). The flash bridge
// (flash_bridge.v) owns JB while it holds the SoC in reset; it is the only logic besides the reset.
module arty_top #(
    parameter real CLK_DIVIDE = 19.0,
    parameter FORCE_RDLATE   = 0,    // test only: 1 ORs 1 into ui_in[0] (qspi_rd_late), as SW0 does
    parameter FORCE_NOSTREAM = 0,    // test only: 1 ORs 1 into ui_in[2] (no flash streaming), as SW1 does
    parameter REL_BIT        = 21,   // the bridge's 'X' reset hold, 2^REL_BIT clocks (a sim bench shortens it)
    parameter BENCH          = 0,    // 1: the bench actor (rtl/bench_actor.v) between the pins and the SoC: gamepad, cue handler, meters; 0 = the fA netlist
    parameter IN_DELAY       = 0     // test only: JB data inputs into the SoC pass through this many clk register stages (0..3), a longer round trip
) (
    input  wire       CLK100MHZ,
    input  wire       ck_rst,          // RESET button, active low
    input  wire [3:0] sw,
    output wire [3:0] led,
    input  wire [7:0] ja,              // ui_in
    inout  wire [7:0] jb,              // uio
    output wire [7:0] jc,              // uo_out
    input  wire       uart_txd_in,     // from the host
    output wire       uart_rxd_out     // to the host
);
    localparam integer CLK_HZ = 1000000000 / CLK_DIVIDE;

    wire clk, locked;
    arty_clk #(.CLK_DIVIDE(CLK_DIVIDE)) clkgen (.clk_in(CLK100MHZ), .clk_out(clk), .locked(locked));

    wire [735:0] stat;
    reg         rst_n_r = 1'b0;
    wire [7:0] uio_in, uio_out, uio_oe, uo_out;
    wire [7:0] uio_soc_in;
    // ---- flash bridge
    wire       own, br_tx;
    wire [7:0] br_o, br_oe;
    wire        br_we; wire [7:0] br_addr; wire [31:0] br_wdata, br_rdata;
    flash_bridge #(.CLK_HZ(CLK_HZ), .BENCH(BENCH), .REL_BIT(REL_BIT)) bridge (
        .clk(clk), .rst_n(ck_rst & locked), .rx(uart_txd_in), .tx(br_tx), .own(own),
        .uio_o(br_o), .uio_oe(br_oe), .miso(uio_in[2]), .stat(stat),
        .reg_we(br_we), .reg_addr(br_addr), .reg_wdata(br_wdata), .reg_rdata(br_rdata));

    // ---- passive run monitor (debug aid for the bridge's 'S' command): counters since the SoC's last reset release
    reg [23:0] sck_n = 0; reg [7:0] cs0_n = 0, cs1_n = 0, cs2_n = 0, tx_n = 0, rel_n = 0;
    reg sck_q = 0, cs0_q = 1, cs1_q = 1, cs2_q = 1, tx_q = 1, rn_q = 0;
    reg [7:0] s_out = 0, s_oe = 0, s_in = 0, s_uo = 0;       // the pins in the last clock the SoC ran
    always @(posedge clk) if (rst_n_r) begin s_out <= uio_out; s_oe <= uio_oe; s_in <= uio_in; s_uo <= uo_out; end
    // the first 128 clocks of the 4th flash chip select (the first instruction read): {SCK, SD3, SD2, SD1, SD0} per clock
    reg [639:0] trace = 0; reg [7:0] tr_n = 8'hFF; reg tr_arm = 1;
    always @(posedge clk) begin
        if (rst_n_r && !rn_q) begin tr_n <= 8'hFF; tr_arm <= 1; end
        else if (rst_n_r) begin
            if (tr_arm && cs0_n == 8'd3 && ~(uio_out[0] | ~uio_oe[0]) & cs0_q) begin tr_arm <= 0; tr_n <= 0; end
            else if (tr_n < 8'd128) begin
                trace[tr_n*5 +: 5] <= {uio_out[3] & uio_oe[3], uio_in[5], uio_in[4], uio_in[2], uio_in[1]};
                tr_n <= tr_n + 1'b1;
            end
        end
    end
    assign stat = {trace, s_uo, s_in, s_oe, s_out, rel_n, tx_n, cs2_n, cs1_n, cs0_n, sck_n};
    always @(posedge clk) begin
        sck_q <= uio_out[3] & uio_oe[3]; cs0_q <= uio_out[0] | ~uio_oe[0]; cs1_q <= uio_out[6] | ~uio_oe[6];
        cs2_q <= uio_out[7] | ~uio_oe[7]; tx_q <= uo_out[4]; rn_q <= rst_n_r;
        if (rst_n_r && !rn_q) begin sck_n <= 0; cs0_n <= 0; cs1_n <= 0; cs2_n <= 0; tx_n <= 0; rel_n <= rel_n + 1'b1; end
        else if (rst_n_r) begin
            if (uio_out[3] & uio_oe[3] & ~sck_q && sck_n != 24'hFFFFFF) sck_n <= sck_n + 1'b1;
            if (~(uio_out[0] | ~uio_oe[0]) & cs0_q && cs0_n != 8'hFF) cs0_n <= cs0_n + 1'b1;
            if (~(uio_out[6] | ~uio_oe[6]) & cs1_q && cs1_n != 8'hFF) cs1_n <= cs1_n + 1'b1;
            if (~(uio_out[7] | ~uio_oe[7]) & cs2_q && cs2_n != 8'hFF) cs2_n <= cs2_n + 1'b1;
            if (~uo_out[4] & tx_q && tx_n != 8'hFF) tx_n <= tx_n + 1'b1;
        end
    end

    // ---- reset: asynchronous assert, released 65536 clocks after ck_rst, lock and ~own allow it
    wire        rst_async_n = ck_rst & locked & ~own;
    reg  [15:0] rst_cnt = 16'd0;
    always @(posedge clk or negedge rst_async_n) begin
        if (!rst_async_n) begin rst_cnt <= 16'd0; rst_n_r <= 1'b0; end
        else if (&rst_cnt) rst_n_r <= 1'b1;
        else rst_cnt <= rst_cnt + 1'b1;
    end

    // ---- the wrapper
    wire [7:0] ui_phys = {ja[7:4], ja[3] & uart_txd_in, ja[2] | sw[1] | FORCE_NOSTREAM[0], ja[1], ja[0] | sw[0] | FORCE_RDLATE[0]};
    wire [7:0] ui_in;
    wire       soc_rst_n;
    generate if (BENCH) begin : BA
        reg own_q = 1'b0;
        always @(posedge clk) own_q <= own;
        bench_actor act (
            .clk(clk), .rst_n(ck_rst & locked), .run_start(own_q & ~own), .soc_run(rst_n_r),
            .uo_out(uo_out), .uio_oe(uio_oe), .ui_phys(ui_phys), .ui_out(ui_in), .soc_rst_n(soc_rst_n),
            .we(br_we), .addr(br_addr), .wdata(br_wdata), .rdata(br_rdata));
    end else begin : NA
        assign ui_in = ui_phys;
        assign soc_rst_n = 1'b1;
        assign br_rdata = 32'h0;
    end endgenerate
    tt_um_alfadelta10010_alphaone_soc soc (
        .ui_in(ui_in), .uo_out(uo_out), .uio_in(uio_soc_in), .uio_out(uio_out), .uio_oe(uio_oe),
        .ena(1'b1), .clk(clk), .rst_n(rst_n_r & soc_rst_n));

    // ---- JB: the SoC's uio, or the bridge's SPI master while it holds the bus
    genvar i;
    generate for (i = 0; i < 8; i = i + 1) begin : UIO
        assign jb[i] = own ? (br_oe[i] ? br_o[i] : 1'bz) : (uio_oe[i] ? uio_out[i] : 1'bz);
    end endgenerate
    assign uio_in = jb;
    // test-only IN_DELAY: IN_DELAY clk register stages between the JB pins and the SoC's uio_in (the bridge and the monitor see the pins)
    reg [7:0] in_d1 = 0, in_d2 = 0, in_d3 = 0;
    always @(posedge clk) begin in_d1 <= uio_in; in_d2 <= in_d1; in_d3 <= in_d2; end
    assign uio_soc_in = IN_DELAY == 0 ? uio_in : IN_DELAY == 1 ? in_d1 : IN_DELAY == 2 ? in_d2 : in_d3;

    assign jc = uo_out;
    assign uart_rxd_out = uo_out[4] & br_tx;
    assign led = {ui_in[3], uo_out[4], ~rst_n_r, locked};
endmodule
