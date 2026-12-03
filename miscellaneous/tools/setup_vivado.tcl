set script_dir [file dirname [file normalize [info script]]]
set project_root [file normalize [file join $script_dir .. ..]]
set project_dir [file join $project_root miscellaneous vivado ProjectCA]

file mkdir [file dirname $project_dir]
create_project ProjectCA $project_dir -part xc7a35tcpg236-1 -force
set_property target_language Verilog [current_project]

set rtl_files [glob -nocomplain [file join $project_root rtl *.v]]
if {[llength $rtl_files] == 0} {
    error "No Verilog design sources found in rtl/"
}
add_files -norecurse $rtl_files

add_files -norecurse [list \
    [file join $project_root miscellaneous program-images task1_fsm.mem] \
    [file join $project_root miscellaneous program-images task2_reaction.mem]]
set_property file_type {Memory Initialization Files} [get_files *.mem]

add_files -fileset constrs_1 -norecurse \
    [file join $project_root constraints project_basys3.xdc]

set_property top TopLevelProcessor [current_fileset]
set_property generic {MEM_FILE=task1_fsm.mem} [current_fileset]
update_compile_order -fileset sources_1

launch_runs synth_1 -jobs 2
wait_on_run synth_1
set synth_status [get_property STATUS [get_runs synth_1]]
puts "Synthesis status: $synth_status"
if {![string match "*Complete*" $synth_status]} {
    error "Synthesis did not complete successfully: $synth_status"
}
