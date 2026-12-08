source inputs.tcl
source platform.tcl

foreach lef $layout_lefs {
    read_lef $lef
}
read_liberty library.lib
if {$macro_master ne ""} { read_liberty macro.lib }
read_verilog mapped.v
link_design $design_top
read_sdc constraints.sdc

initialize_floorplan -die_area $die_area -core_area $core_area -site $floorplan_site
configure_tracks_and_routing
if {$macro_master ne ""} {
    set macros {}
    foreach inst [[ord::get_db_block] getInsts] {
        if {[[$inst getMaster] getName] eq $macro_master} { lappend macros $inst }
    }
    if {[llength $macros] != 1} { error "Expected one $macro_master instance" }
    place_macro -macro_name [[lindex $macros 0] getName] -location $macro_location
}
place_platform_pins
create_platform_power_grid

global_placement -density $placement_density
estimate_parasitics -placement
repair_design
detailed_placement
clock_tree_synthesis -buf_list $clock_buffers -root_buf $clock_root_buffer
detailed_placement
set_propagated_clock [all_clocks]
estimate_parasitics -placement
repair_timing -setup
repair_timing -hold
detailed_placement
check_placement
global_connect
global_route
detailed_route -output_drc drc.rpt

if {![design_is_routed]} {
    error "Detailed routing incomplete"
}
set violations [detailed_route_num_drvs]
if {$violations != 0} {
    error "Detailed routing has $violations DRC violations"
}
puts "Detailed routing complete with zero OpenROAD detailed-router violations."
write_db layout.odb
write_def viewer/$design_top.def
