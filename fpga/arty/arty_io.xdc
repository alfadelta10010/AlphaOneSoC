## Optional JB (QSPI Pmod) timing, read by build.tcl when IO_CONSTR=1. Reference: the SoC's SCK is launched by clk, so
## the clock the pad data is timed against is the MMCM clock. Numbers (docs/qspi-memories.md):
##   input : data returns tOBUF(<=5) + tCLQV(6, flash; PSRAM tACLK 5.5) + Pmod + cable (2 x 1) after a clk edge -> max 13 ns;
##           it holds tCLQX(1.5) after the next SCK edge plus the shortest path (3) -> min 4.5 ns.
##   output: flash/PSRAM setup (tDVCH / tDVCL ~2 ns) + cable 1 ns -> output delay max 3; hold 2 ns minus cable -> min -1.
set clk_main [get_clocks -of_objects [get_pins clkgen/bufg/O]]
## (IOB packing was tried: the pad nets drive several flops and logic in the SoC, so Vivado cannot pack them; no IOB property.)
set_input_delay  -clock $clk_main -max 13.0 [get_ports {jb[*]}]
set_input_delay  -clock $clk_main -min  4.5 [get_ports {jb[*]}]
## qspi_ctrl's DDR path captures io_in on negedge clk (cap_n) and drives nib_n from negedge flops, and the flash launches DDR data
## on both SCK edges: the falling-edge groups
set_input_delay  -clock $clk_main -clock_fall -max 13.0 -add_delay [get_ports {jb[*]}]
set_input_delay  -clock $clk_main -clock_fall -min  4.5 -add_delay [get_ports {jb[*]}]
set_output_delay -clock $clk_main -max  3.0 [get_ports {jb[*]}]
set_output_delay -clock $clk_main -min -1.0 [get_ports {jb[*]}]
set_output_delay -clock $clk_main -clock_fall -max  3.0 -add_delay [get_ports {jb[*]}]
set_output_delay -clock $clk_main -clock_fall -min -1.0 -add_delay [get_ports {jb[*]}]
## The run monitor in arty_top.v (trace_reg, s_*_reg and the counters) is debug logic, not the SoC: not timed
set_false_path -from [get_ports {jb[*]}] -to [get_cells -hier -filter {NAME =~ trace_reg* || NAME =~ s_in_reg* || NAME =~ s_out_reg* || NAME =~ s_oe_reg* || NAME =~ s_uo_reg* || NAME =~ sck_n_reg* || NAME =~ cs?_n_reg* || NAME =~ tx_n_reg* || NAME =~ *_q_reg}]
