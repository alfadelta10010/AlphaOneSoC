// yosys pre-check only: blackboxes of the two Xilinx primitives arty_clk.v instantiates (Vivado knows them).
(* blackbox *) module BUFG (input I, output O); endmodule
(* blackbox *) module MMCME2_BASE #(parameter BANDWIDTH = "", CLKIN1_PERIOD = 0.0, DIVCLK_DIVIDE = 1, CLKFBOUT_MULT_F = 5.0,
    CLKFBOUT_PHASE = 0.0, CLKOUT0_DIVIDE_F = 1.0, CLKOUT0_DUTY_CYCLE = 0.5, CLKOUT0_PHASE = 0.0, REF_JITTER1 = 0.0, STARTUP_WAIT = "")
  (input CLKIN1, CLKFBIN, RST, PWRDWN, output CLKFBOUT, CLKFBOUTB, CLKOUT0, CLKOUT0B, CLKOUT1, CLKOUT1B, CLKOUT2, CLKOUT2B,
   CLKOUT3, CLKOUT3B, CLKOUT4, CLKOUT5, CLKOUT6, LOCKED);
endmodule
