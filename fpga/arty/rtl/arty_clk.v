// 100 MHz oscillator -> project clock through an MMCM: VCO = 100 MHz * 10 / 1 = 1000 MHz,
// CLKOUT0 = VCO / CLK_DIVIDE. 19.0 = 52.6316 MHz = 19.0 ns, the shipped clock exactly.
// F_MHZ choices: CLK_DIVIDE 19 -> 52.63, 20 -> 50, 25 -> 40, 32 -> 31.25.
// Under SIM (the Icarus / Verilator benches) the input clock is used as is and locked = 1.
module arty_clk #(
    parameter real CLK_DIVIDE = 19.0
) (
    input  wire clk_in,
    output wire clk_out,
    output wire locked
);
`ifdef SIM
    assign clk_out = clk_in;
    assign locked  = 1'b1;
`else
    wire clkfb, clk_mmcm;
    MMCME2_BASE #(
        .BANDWIDTH        ("OPTIMIZED"),
        .CLKIN1_PERIOD    (10.0),
        .DIVCLK_DIVIDE    (1),
        .CLKFBOUT_MULT_F  (10.0),
        .CLKFBOUT_PHASE   (0.0),
        .CLKOUT0_DIVIDE_F (CLK_DIVIDE),
        .CLKOUT0_DUTY_CYCLE(0.5),
        .CLKOUT0_PHASE    (0.0),
        .REF_JITTER1      (0.01),
        .STARTUP_WAIT     ("FALSE")
    ) mmcm (
        .CLKIN1(clk_in), .CLKFBIN(clkfb), .CLKFBOUT(clkfb), .CLKFBOUTB(),
        .CLKOUT0(clk_mmcm), .CLKOUT0B(), .CLKOUT1(), .CLKOUT1B(), .CLKOUT2(), .CLKOUT2B(),
        .CLKOUT3(), .CLKOUT3B(), .CLKOUT4(), .CLKOUT5(), .CLKOUT6(),
        .LOCKED(locked), .RST(1'b0), .PWRDWN(1'b0)
    );
    BUFG bufg (.I(clk_mmcm), .O(clk_out));
`endif
endmodule
