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

proc place_design_floorplan {} {
    chip_pads

    # Mirrored west banks and east banks frame a central channel for logic,
    # cache and artwork. Each 4 KiB bank retains a routing channel on all sides.
    # The 152.190 um macro width is a multiple of the 0.190 um Metal2 pitch.
    # Put both edges on track centers so the first outside track clears the
    # built-in obstruction by 0.155 um for a minimum-width wire.
    set bank_column_x {180.025 359.955 540.075 720.005 1719.975 1900.095 2080.025 2259.955}
    set bank 0
    foreach name [chip_memory $::macro_master 128] {
        set col [expr {$bank / 16}]
        set x [lindex $bank_column_x $col]
        set y [expr {180 + 144 * ($bank % 16)}]
        set orientation [expr {$col < 4 ? "MY" : "R0"}]
        place_macro -macro_name $name -location [list $x $y] -orientation $orientation
        incr bank
    }

    set cache 0
    foreach name [chip_memory fakeram45_64x32 14] {
        set x [expr {1050 + 60 * ($cache % 7)}]
        set y [expr {1240 + 90 * ($cache / 7)}]
        place_macro -macro_name $name -location [list $x $y]
        incr cache
    }

    # Center the 307.2 um plaque on the die and keep its top edge at 2312 um.
    # Only metal1 follow-pin rails may cross below the artwork.
    place_decoration RD_SILICON_ART art 1146.4 2030.4 R0 \
        {metal1 metal2 metal3 metal4 metal5 metal6 metal7 metal8 metal9}
    place_decoration RD_SEALRING_H seal_ring_s 1 1
    place_decoration RD_SEALRING_H seal_ring_n 1 2593 MX
    place_decoration RD_SEALRING_V seal_ring_w 1 7
    place_decoration RD_SEALRING_V seal_ring_e 2593 7 MY
}
