source inputs.tcl
source platform.tcl
source chip.tcl
if {$design_floorplan ne ""} { source $design_floorplan }

foreach lef $layout_lefs {
    read_lef $lef
}
read_liberty library.lib
foreach lib $macro_liberties { read_liberty $lib }
if {$pad_liberty ne ""} { read_liberty $pad_liberty }
read_verilog mapped.v
if {[info exists fixture_netlist] && $fixture_netlist ne ""} { read_verilog $fixture_netlist }
link_design $design_top
read_sdc constraints.sdc

initialize_floorplan -die_area $die_area -core_area $core_area -site $floorplan_site
configure_tracks_and_routing
if {$signal_routing_layers ne ""} {
    set_routing_layers -signal $signal_routing_layers -clock metal3-metal6
}
set packaged [llength [info procs place_design_floorplan]]
if {$packaged} {
    # The design floorplan owns the pad ring, macro and decoration placement.
    place_design_floorplan
} else {
    if {$macro_master ne ""} {
        set macros {}
        foreach inst [[ord::get_db_block] getInsts] {
            if {[[$inst getMaster] getName] eq $macro_master} { lappend macros $inst }
        }
        if {[info exists macro_placements] && [llength $macro_placements]} {
            if {[llength $macros] != [llength $macro_placements]} { error "Unexpected SRAM count" }
            foreach placement $macro_placements {
                lassign $placement instance x y
                place_macro -macro_name $instance -location [list $x $y]
            }
        } else {
            if {[llength $macros] != 1} { error "Expected one $macro_master instance" }
            place_macro -macro_name [[lindex $macros 0] getName] -location $macro_location
        }
    }
    place_platform_pins
}
create_platform_power_grid $packaged

global_placement -density $placement_density
estimate_parasitics -placement
repair_design
detailed_placement
if {[info exists placement_seed] && $placement_seed ne ""} {
    improve_placement -random_seed $placement_seed
    check_placement
}
clock_tree_synthesis -buf_list $clock_buffers -root_buf $clock_root_buffer
detailed_placement
set_propagated_clock [all_clocks]
estimate_parasitics -placement
if {[info exists fixture_netlist] && $fixture_netlist ne ""} {
    puts "CHAR pre_setup [sta::worst_slack -max]"
}
repair_timing -setup
repair_timing -hold
detailed_placement
check_placement
global_connect
global_route
set detail_route_args {-output_drc drc.rpt}
if {$packaged} {
    write_db global-route.odb
    lappend detail_route_args -drc_report_iter_step 1
}
detailed_route {*}$detail_route_args

if {![design_is_routed]} {
    error "Detailed routing incomplete"
}
set violations [detailed_route_num_drvs]
if {$violations != 0} {
    if {$packaged} {
        write_db drc-failed.odb
        write_def drc-failed.def
    }
    error "Detailed routing has $violations DRC violations"
}
puts "Detailed routing complete with zero OpenROAD detailed-router violations."
if {$packaged} {
    # Fill the rows so the die has continuous wells and supply rails.
    filler_placement $filler_cells
    check_placement
}
write_db layout.odb
write_def viewer/$design_top.def
