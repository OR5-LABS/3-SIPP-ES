# vivado -mode batch -source scripts/build.tcl -tclargs <firmware.mem> <CLK_MHZ> <out dir> [1 = compact core]
# Exits non-zero (and writes no bitstream) if timing is not met.
lassign $argv mem mhz out compact
if {$compact eq ""} { set compact 0 }
set root [file normalize [file join [file dirname [info script]] ..]]
set rtl  [file normalize $root/../../rtl]
set cells [file normalize $root/../../shared/three_sipp_esr/rtl]
file mkdir $out
file copy -force [file normalize $mem] $out/firmware.mem
cd $out
foreach m {pkg regfile immgen rvc csr} { read_verilog -sv $cells/three_sipp_esr_$m.sv }
read_verilog -sv $rtl/three_sipp_fetch.sv $rtl/three_sipp_div.sv $rtl/three_sipp_alu.sv $rtl/three_sipp_es_core.sv $root/rtl/arty_soc.sv $root/rtl/arty_top.sv
read_xdc $root/rtl/arty_a7_100t.xdc
read_mem firmware.mem
synth_design -top arty_top -part xc7a100tcsg324-1 -include_dirs $cells -generic CLK_MHZ=$mhz -generic COMPACT=$compact
# Placement, optimisation and routing work against 0.4 ns of extra margin; the final reports do not.
set ck [get_clocks -of_objects [get_pins -hier -filter {NAME =~ *u_bufg/O}]]
set_clock_uncertainty -setup 0.4 $ck
opt_design -directive Explore
# the compact core needs another placement for 110 MHz
place_design -directive [expr {[string is true -strict $compact] ? "ExtraNetDelay_high" : "ExtraTimingOpt"}]
phys_opt_design -directive AggressiveExplore
route_design -directive AggressiveExplore
phys_opt_design -directive AggressiveExplore
route_design -directive Explore          ;# the optimisation can leave nets unrouted
set_clock_uncertainty -setup 0 $ck
report_utilization     -file util.rpt
report_utilization     -hierarchical -file util_hier.rpt
report_timing_summary  -file timing.rpt
report_timing -max_paths 30 -nworst 1 -unique_pins -file paths.rpt
set wns [get_property SLACK [get_timing_paths -max_paths 1 -setup]]
set whs [get_property SLACK [get_timing_paths -max_paths 1 -hold]]
puts "RESULT clk=${mhz}MHz WNS=$wns WHS=$whs"
if {$wns < 0 || $whs < 0} { puts "ERROR: timing not met, do not use this bitstream"; exit 1 }
write_bitstream -force core.bit
