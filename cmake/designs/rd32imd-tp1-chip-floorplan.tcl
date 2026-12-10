# Word-wide ROM bus around the perimeter. Along each edge, core and IO
# supplies break up the signal runs and feed the abutting pad-ring buses.
proc pad_bits {port first last} {
    set names {}
    set step [expr {$first <= $last ? 1 : -1}]
    for {set bit $first} {$bit != $last + $step} {incr bit $step} {
        lappend names pad_${port}_$bit
    }
    return $names
}

proc chip_pads {} {
    set supplies [dict create]
    foreach side {s e n w} {
        foreach pair {0 1} {
            dict set supplies pad_vdd_${side}$pair VDD
            dict set supplies pad_vss_${side}$pair VSS
        }
        dict set supplies pad_vddio_$side VDDIO
        dict set supplies pad_vssio_$side VSSIO
    }
    dict set supplies pad_vddio_n1 VDDIO
    dict set supplies pad_vssio_n1 VSSIO
    set rows [dict create \
        IO_SOUTH [concat pad_vddio_s [pad_bits rom_data 0 5] pad_vdd_s0 pad_vss_s0 \
            [pad_bits rom_data 6 11] pad_vdd_s1 pad_vss_s1 pad_vssio_s] \
        IO_EAST [concat pad_vssio_e [pad_bits rom_data 12 17] pad_vdd_e0 pad_vss_e0 \
            [pad_bits rom_data 18 23] pad_vdd_e1 pad_vss_e1 pad_vddio_e] \
        IO_NORTH [concat pad_vddio_n [pad_bits rom_address 15 22] pad_vdd_n0 pad_vss_n0 \
            [pad_bits rom_data 31 24] pad_vdd_n1 pad_vss_n1 pad_vssio_n pad_vddio_n1 pad_vssio_n1] \
        IO_WEST [concat pad_vssio_w pad_clk pad_reset pad_rx pad_tx pad_halted pad_vdd_w0 pad_vss_w0 \
            [pad_bits rom_address 2 14] pad_vdd_w1 pad_vss_w1 pad_vddio_w]]
    place_pad_ring 15 $rows $supplies
}

proc chip_memory {master count} {
    set names {}
    foreach inst [[ord::get_db_block] getInsts] {
        if {[[$inst getMaster] getName] eq $master} { lappend names [$inst getName] }
    }
    if {[llength $names] != $count} { error "Expected $count $master instances, found [llength $names]" }
    return [lsort -dictionary $names]
}

proc keepout_sram_metal2 {name} {
    set block [ord::get_db_block]
    set layer [[$block getTech] findLayer metal2]
    set box [[$block findInst $name] getBBox]
    # These SRAMs have Metal3 signal pins and no Metal2 pins. Their Metal2
    # obstruction ends at the macro edge. Leave one minimum wire plus
    # clearance outside it so the router cannot use a tight edge track.
    set margin [ord::microns_to_dbu 0.14]
    odb::dbObstruction_create $block $layer \
        [expr {[$box xMin] - $margin}] [expr {[$box yMin] - $margin}] \
        [expr {[$box xMax] + $margin}] [expr {[$box yMax] + $margin}]
}

proc place_design_floorplan {} {
    chip_pads

    # Mirrored west banks and east banks frame a central channel for logic,
    # cache and artwork. Each 4 KiB bank retains a routing channel on all sides.
    set bank 0
    foreach name [chip_memory $::macro_master 128] {
        set col [expr {$bank / 16}]
        # Shift column 5 by half a Metal2 pitch. Its old phase put the
        # adjacent track 60 nm from the obstruction, below the 70 nm rule.
        set x [lindex {180 360 540 720 1720 1900.095 2080 2260} $col]
        set y [expr {180 + 144 * ($bank % 16)}]
        set orientation [expr {$col < 4 ? "MY" : "R0"}]
        place_macro -macro_name $name -location [list $x $y] -orientation $orientation
        keepout_sram_metal2 $name
        incr bank
    }

    set cache 0
    foreach name [chip_memory fakeram45_64x32 14] {
        set x [expr {1050 + 60 * ($cache % 7)}]
        set y [expr {1240 + 90 * ($cache / 7)}]
        place_macro -macro_name $name -location [list $x $y]
        incr cache
    }

    # Art is kept away from logic and lower-layer signals. The only permitted
    # overlap is the metal1 follow-pin rails.
    place_decoration RD_SILICON_ART art 1100 2160 R0 \
        {metal1 metal2 metal3 metal4 metal5 metal6 metal7 metal8 metal9}
    place_decoration RD_SEALRING_H seal_ring_s 1 1
    place_decoration RD_SEALRING_H seal_ring_n 1 2593 MX
    place_decoration RD_SEALRING_V seal_ring_w 1 7
    place_decoration RD_SEALRING_V seal_ring_e 2593 7 MY
}
