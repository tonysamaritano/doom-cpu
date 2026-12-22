# Structural checks for a die with a pad ring: every port lands on one pad,
# the ring is closed by four corners, every pad has a bond pad, and the art keepout allows only metal1 follow-pin rails.
set counts [dict create]
foreach inst [$block getInsts] {
    dict incr counts [[$inst getMaster] getType]
    if {[[$inst getMaster] getName] eq $::pad_bond} {dict incr counts BOND}
}
foreach bterm [$block getBTerms] {
    set net [$bterm getNet]
    if {[$net getSigType] in {POWER GROUND}} {continue}
    set pads 0
    foreach iterm [$net getITerms] {
        if {
            [string match PAD* [[[$iterm getInst] getMaster] getType]]
            && [[$iterm getMTerm] getName] eq $::pad_pin
        } {incr pads}
    }
    if {$pads != 1 || [llength [$bterm getBPins]] != 1} {
        error "Port [$bterm getName] must land on exactly one placed bond pad terminal"
    }
    dict incr counts PORT
}
set pads 0
foreach type {PAD_INPUT PAD_OUTPUT PAD_INOUT PAD_POWER} {
    if {[dict exists $counts $type]} {incr pads [dict get $counts $type]}
}
if {![dict exists $counts ENDCAP_BOTTOMLEFT] || [dict get $counts ENDCAP_BOTTOMLEFT] != 4} {
    error "Pad ring needs four corner cells"
}
if {![dict exists $counts BOND] || [dict get $counts BOND] != $pads} {
    error "Every one of the $pads pads needs a bond pad"
}
set art [$block findInst art]
if {$art eq "NULL"} {error "Silicon art macro is missing"}
set box [$art getBBox]
set area [list [$box xMin] [$box yMin] [$box xMax] [$box yMax]]
set below {metal1 metal2 metal3 metal4 metal5 metal6 metal7 metal8 metal9}
foreach net [$block getNets] {
    set wire [$net getWire]
    if {$wire ne "NULL" && [wire_enters $wire $area $below]} {
        error "Net [$net getName] is routed under the silicon art"
    }
    foreach swire [$net getSWires] {
        foreach sbox [$swire getWires] {
            if {
                [$sbox xMin] >= [lindex $area 2]
                || [$sbox xMax] <= [lindex $area 0] || [$sbox yMin] >= [lindex $area 3]
                || [$sbox yMax] <= [lindex $area 1]
            } {
                continue
            }
            if {[$sbox isVia]} {
                error "Special net [$net getName] has a via under the silicon art"
            }
            set layer [[$sbox getTechLayer] getName]
            if {$layer in $below && ($layer ne "metal1" || [$sbox getWireShapeType] ne "FOLLOWPIN")} {
                error "Special net [$net getName] has unexpected $layer routing under the silicon art"
            }
        }
    }
}
puts "Verified pad ring: $pads pads ([dict get $counts PORT] signal ports), [dict get $counts BOND] bond pads,\
4 corners; art [[$art getMaster] getName] keepout permits only metal1 follow-pin rails below the art."
