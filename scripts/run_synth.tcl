# SHYqwq 26.12.01
# Synthesis + utilization/timing reports (no place and route, no bitstream)
# Usage: vivado.bat -mode batch -source scripts/run_synth.tcl

set scriptDir [file dirname [file normalize [info script]]]
set projHome  [file normalize [file join $scriptDir ..]]
set projFile  [file join $projHome 012_bighw_midi.xpr]
set rptDir    [file join $projHome reports]
file mkdir $rptDir

open_project $projFile
reset_run synth_1
launch_runs synth_1
wait_on_run synth_1

set progress [get_property PROGRESS [get_runs synth_1]]
set status   [get_property STATUS [get_runs synth_1]]
if {$progress ne "100%"} {
    error "Synthesis incomplete: PROGRESS=$progress STATUS=$status"
}
if {$status ne "synth_design Complete!"} {
    error "Unexpected synthesis status: $status"
}

open_run synth_1 -name synth_1
report_utilization    -file [file join $rptDir post_synth_utilization.rpt]
report_timing_summary -max_paths 10 -file [file join $rptDir post_synth_timing_summary.rpt]
report_clocks         -file [file join $rptDir post_synth_clocks.rpt]
check_timing          -file [file join $rptDir post_synth_check_timing.rpt]
close_design
close_project
puts "Reports written to $rptDir"
