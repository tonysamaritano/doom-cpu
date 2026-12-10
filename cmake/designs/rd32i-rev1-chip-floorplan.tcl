# Pad lists run left to right along horizontal edges and bottom to top
# along vertical edges. Keep ROM bus bits together where the sides meet.
proc pad_bits {port first last} {
    set names {}
    for {set bit $first} {$bit <= $last} {incr bit} {
        lappend names pad_${port}_$bit
    }
    return $names
}

proc place_design_floorplan {} {
    set supplies {
        pad_vdd_s VDD pad_vss_s VSS pad_vdd_e VDD pad_vss_e VSS
        pad_vdd_n VDD pad_vss_n VSS pad_vdd_w VDD pad_vss_w VSS
        pad_vddio_s VDDIO pad_vssio_s VSSIO pad_vddio_e VDDIO pad_vssio_e VSSIO
    }
    set rows [dict create \
        IO_SOUTH [concat pad_vddio_s [pad_bits rom_data 0 6] pad_vdd_s pad_vss_s \
            [pad_bits rom_data 7 13] pad_vssio_s] \
        IO_EAST [concat pad_vssio_e [pad_bits rom_data 14 20] pad_vdd_e pad_vss_e \
            [pad_bits rom_data 21 27] pad_vddio_e] \
        IO_NORTH [concat [pad_bits rom_address 11 22] pad_vdd_n pad_vss_n [pad_bits rom_data 28 31]] \
        IO_WEST [concat pad_clk pad_reset pad_rx pad_tx pad_halted pad_vdd_w pad_vss_w \
            [pad_bits rom_address 2 10]]]
    place_pad_ring 12 $rows $supplies

    set block [ord::get_db_block]
    set banks {}
    foreach inst [$block getInsts] {
        if {[[$inst getMaster] getName] eq $::macro_master} { lappend banks [$inst getName] }
    }
    if {[llength $banks] != 4} { error "Expected four data SRAM banks; found [llength $banks]" }
    set y 150
    foreach bank [lsort -dictionary $banks] {
        # Match the Metal2 track phase at both tall edges of the SRAM.
        place_macro -macro_name $bank -location [list 150.005 $y] -orientation MY
        set height [ord::dbu_to_microns [[[$block findInst $bank] getMaster] getHeight]]
        set y [expr {$y + $height + 10.4}]
    }

    # The artwork sits above the logic on the east side with a routing
    # keepout under its entire outline, clear of the SRAM and pad rows.
    place_decoration RD_SILICON_ART art 330 350 R0 \
        {metal1 metal2 metal3 metal4 metal5 metal6 metal7 metal8 metal9}
    lassign $::die_area x0 y0 x1 y1
    place_decoration RD_SEALRING_H seal_ring_s 1 1
    place_decoration RD_SEALRING_H seal_ring_n 1 [expr {$y1 - 7}] MX
    place_decoration RD_SEALRING_V seal_ring_w 1 7
    place_decoration RD_SEALRING_V seal_ring_e [expr {$x1 - 7}] 7 MY
}
