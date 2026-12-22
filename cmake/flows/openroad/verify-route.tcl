source inputs.tcl
source platform.tcl

# True when any routed segment or via of a wire touches the box on a layer
# below the art layer.
proc wire_enters {wire box layers} {
    lassign $box x0 y0 x1 y1
    set decoder [odb::dbWireDecoder]
    $decoder begin $wire
    set previous {}
    set layer {}
    while {1} {
        set op [$decoder next]
        if {$op == $odb::dbWireDecoder_END_DECODE} {break}
        if {
            $op in [list $odb::dbWireDecoder_PATH $odb::dbWireDecoder_JUNCTION $odb::dbWireDecoder_SHORT \
                $odb::dbWireDecoder_VWIRE]
        } {
            set layer [[$decoder getLayer] getName]
            set previous {}
        } elseif {$op in [list $odb::dbWireDecoder_POINT $odb::dbWireDecoder_POINT_EXT]} {
            set point [lrange [$decoder getPoint] 0 1]
            if {$previous eq ""} {set previous $point}
            lassign $previous px py
            lassign $point qx qy
            if {
                $layer in $layers && [expr {min($px, $qx)}] <= $x1 && [expr {max($px, $qx)}] >= $x0
                && [expr {min($py, $qy)}] <= $y1 && [expr {max($py, $qy)}] >= $y0
            } {
                return 1
            }
            set previous $point
        } elseif {$op in [list $odb::dbWireDecoder_VIA $odb::dbWireDecoder_TECH_VIA]} {
            set layer [[$decoder getLayer] getName]
        }
    }
    return 0
}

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
if {[file isfile verify-design.tcl]} {
    source verify-design.tcl
}
puts "Verified reopened $design_top DEF: $instances instances, $wires nets with regular wires, [llength [$block getBTerms]] ports."
