## Optional JB (QSPI Pmod) timing bounds, read by build.tcl when IO_CONSTR=1.
## The SoC's IO is not single-edge: SDR paths launch/capture on clk rise, DDR paths use negedge flops (qspi_ctrl.v:362) and the capture
## point is a firmware-selected number of half clocks after the SCK edge (ddr_cap). set_input_delay/set_output_delay against one edge
## over-constrains one of the groups (tried: -7.8 ns false violations), so the pad paths are bounded with set_max_delay -datapath_only.
## Numbers (docs/qspi-memories.md, 52.63 MHz, T = 19 ns, SCK = clk/2):
##  pin -> flop: SCK OBUFT (3.6) + tCLQV (6) + Pmod and cable (2 x 1) + setup (0.1) = 11.7 ns of the 19 ns SDR round trip, leaving 7.3;
##               bound the IBUF + routing + logic to 6.5 ns (0.8 ns margin).
##  flop -> pin: the device samples at the next SCK edge, 19 ns later (SDR, posedge-launched) at the pad: 19 + 3.6 (SCK OBUFT)
##               - tDVCH setup 2 - cable 1 = 19.6; bound the data path (clk->Q, logic, OBUFT) to 15 ns. The negedge-launched DDR
##               nibbles (nib_n) have half a clock: 9.5 + 3.6 - 3 = 10.1 -> bound 10 ns.
## The run monitor in arty_top.v (trace_reg, s_*_reg, counters) is debug logic, not the SoC: not timed.
## T = the clock period in ns (build.tcl sets ::arty_T = CLK_DIVIDE; 19 gives the original 6.5 / 10 / 15). WO-A2 headroom builds rescale with T:
## in = T - 12.5, DDR out = T / 2 + 0.5, SDR out = T - 4.
set arty_T [expr {[info exists ::arty_T] ? $::arty_T : 19.0}]
set arty_in [expr {$arty_T - 12.5}]
set arty_ddr [expr {$arty_T / 2.0 + 0.5}]
set arty_out [expr {$arty_T - 4.0}]
set_max_delay -datapath_only $arty_in -from [get_ports {jb[*]}] -to [get_cells -hier -filter {IS_SEQUENTIAL && NAME =~ soc/*}]
set_max_delay -datapath_only $arty_in -from [get_ports {jb[*]}] -to [get_cells -hier -filter {IS_SEQUENTIAL && NAME =~ bridge/*}]
set_max_delay -datapath_only $arty_ddr -from [get_cells -hier -filter {IS_SEQUENTIAL && NAME =~ soc/soc/qspi/nib_n_reg*}] -to [get_ports {jb[*]}]
set_max_delay -datapath_only $arty_out -from [get_cells -hier -filter {IS_SEQUENTIAL && NAME !~ soc/soc/qspi/nib_n_reg*}] -to [get_ports {jb[*]}]
