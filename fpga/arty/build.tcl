# Vivado non-project flow for arty_top. Run on the sandbox through ~/regr/slot.sh --big:
#   vivado -mode batch -nojournal -log build/vivado.log -source build.tcl -tclargs <part> <clk divide> [pindir] [force_rdlate] [force_nostream] [in_delay] [bench]
# part default xc7a100tcsg324-1 (100T) or xc7a35ticsg324-1L; clk divide 19 = 52.63 MHz (default), 20 = 50, 25 = 40, 32 = 31.25,
# 18 = 55.56, 17 = 58.82, 16 = 62.5. Environment: IO_CONSTR=0 drops arty_io.xdc; PLACE_DIR = a place_design directive.
# RTL: pin src/ (from `git archive $PIN src` in build/pin, checked by `make manifest`) minus src/rf_top.v, plus rtl/.
set_param general.maxThreads 2
set part [expr {$argc > 0 ? [lindex $argv 0] : "xc7a100tcsg324-1"}]
set div  [expr {$argc > 1 ? [lindex $argv 1] : 19.0}]
set here [file dirname [file normalize [info script]]]
set rdl  [expr {$argc > 3 ? [lindex $argv 3] : 0}]
set nst  [expr {$argc > 4 ? [lindex $argv 4] : 0}]
set ind  [expr {$argc > 5 ? [lindex $argv 5] : 0}]
set bench [expr {$argc > 6 ? [lindex $argv 6] : 0}]
set ::arty_T $div
set pin  [expr {$argc > 2 ? [lindex $argv 2] : "$here/build/pin"}]
set out  $here/build
file mkdir $out

set fh [open $here/srclist.txt]
foreach l [split [read $fh] "\n"] {
    if {$l ne "" && [string index $l 0] ne "#"} { read_verilog -sv $pin/$l }
}
close $fh
read_verilog -sv [list $here/rtl/arty_clk.v $here/rtl/flash_bridge.v $here/rtl/bench_actor.v $here/rtl/rf_top_fpga.v $here/rtl/arty_top.v]
read_xdc $here/arty.xdc
# arty_io.xdc (the JB pad bounds) is read unless IO_CONSTR=0: builds without it do not boot on several placements (README).
if {!([info exists ::env(IO_CONSTR)] && $::env(IO_CONSTR) == 0)} { read_xdc $here/arty_io.xdc } else { puts "arty: IO_CONSTR=0: no JB pad bounds (experiments only)" }

synth_design -top arty_top -part $part -generic CLK_DIVIDE=$div -generic FORCE_RDLATE=$rdl -generic FORCE_NOSTREAM=$nst -generic IN_DELAY=$ind -generic BENCH=$bench
report_utilization -file $out/util_synth.rpt
opt_design
if {[info exists ::env(PLACE_DIR)] && $::env(PLACE_DIR) ne ""} { place_design -directive $::env(PLACE_DIR) } else { place_design }
phys_opt_design
route_design
phys_opt_design
report_timing_summary -file $out/timing.rpt
write_checkpoint -force $out/post_route.dcp
check_timing -verbose -file $out/check_timing.rpt
report_clocks -file $out/clocks.rpt
report_clock_interaction -file $out/clock_interaction.rpt
report_methodology -file $out/methodology.rpt
report_cdc -file $out/cdc.rpt
report_timing -from [get_ports {jb[*]}] -to [get_cells -hier -filter {NAME =~ soc/* && IS_SEQUENTIAL}] -max_paths 20 -unique_pins -delay_type min_max -file $out/timing_from_jb.rpt
report_timing -from [all_registers] -to [get_ports {jb[*]}] -max_paths 20 -unique_pins -delay_type min_max -file $out/timing_to_jb.rpt
report_timing -from [get_cells -hier -filter {IS_SEQUENTIAL && NAME =~ soc/soc/qspi/sck_reg*}] -to [get_ports {jb[3]}] -max_paths 2 -delay_type min_max -file $out/timing_sck.rpt
report_utilization -hierarchical -file $out/util.rpt
report_drc -file $out/drc.rpt
set setup [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -setup]]
set hold  [get_property SLACK [get_timing_paths -max_paths 1 -nworst 1 -hold]]
puts "arty: part $part clk_divide $div: WNS $setup ns, WHS $hold ns"
report_utilization
if {$setup < 0 || $hold < 0} {
    puts "arty: TIMING NOT MET (WNS $setup, WHS $hold): no bitstream written, see $out/timing.rpt"
    exit 1
}
write_bitstream -force $out/arty.bit
puts "arty: bitstream $out/arty.bit"
