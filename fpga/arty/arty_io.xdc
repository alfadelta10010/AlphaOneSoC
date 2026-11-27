## Optional JB (QSPI Pmod) timing, read by build.tcl when IO_CONSTR=1. Reference: the SoC's SCK is launched by clk, so
## the clock the pad data is timed against is the MMCM clock. Numbers (docs/qspi-memories.md):
##   input : data returns tOBUF(<=5) + tCLQV(6, flash; PSRAM tACLK 5.5) + Pmod + cable (2 x 1) after a clk edge -> max 13 ns;
##           it holds tCLQX(1.5) after the next SCK edge plus the shortest path (3) -> min 4.5 ns.
##   output: flash/PSRAM setup (tDVCH / tDVCL ~2 ns) + cable 1 ns -> output delay max 3; hold 2 ns minus cable -> min -1.
## IOB TRUE asks Vivado to pack the flop that touches a pin into the pad's IOB (it reports where it could not).
set clk_main [get_clocks -of_objects [get_pins clkgen/bufg/O]]
set_property IOB TRUE [get_ports {jb[*]}]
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
