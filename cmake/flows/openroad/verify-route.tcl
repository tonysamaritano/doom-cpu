source inputs.tcl
source platform.tcl

foreach lef $layout_lefs {
    read_lef $lef
}
read_def viewer/$design_top.def
set block [ord::get_db_block]
if {[$block getName] ne $design_top} {
    error "Reopened DEF does not contain $design_top"
}
if {![design_is_routed]} {
    error "Reopened DEF contains unrouted nets"
}
check_placement

set wires 0
foreach net [$block getNets] {
    if {[$net getWire] ne "NULL"} {
        incr wires
    }
}
set instances [llength [$block getInsts]]
if {$instances == 0 || $wires == 0} {
    error "Reopened DEF has no placed instances or routed nets"
}
foreach net $power_nets {
    check_power_grid -net $net
}
puts "Verified reopened $design_top DEF: $instances instances, $wires nets with regular wires, [llength [$block getBTerms]] ports."
