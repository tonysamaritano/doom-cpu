set floorplan_site FreePDK45_38x28_10R_NP_162NW_34O
set clock_buffers {CLKBUF_X1 CLKBUF_X2 CLKBUF_X3}
set clock_root_buffer CLKBUF_X3
set power_nets {VDD VSS}
set filler_cells {FILLCELL_X32 FILLCELL_X16 FILLCELL_X8 FILLCELL_X4 FILLCELL_X2 FILLCELL_X1}

# RDIO45 bond pad ring (cmake/platforms/nangate45/io). All four supplies run
# on abutting ring buses; VDD and VSS also feed the core PDN ring.
set pad_site RDIO45_SITE
set pad_corner_site RDIO45_CSITE
set pad_corner RDIO45_CORNER
set pad_fillers {RDIO45_FILL10 RDIO45_FILL5 RDIO45_FILL2 RDIO45_FILL1}
set pad_bond RDIO45_BOND
set pad_bond_offset {2 6}
set pad_pin PAD
set pad_supply_masters {VDD RDIO45_VDD VSS RDIO45_VSS VDDIO RDIO45_VDDIO VSSIO RDIO45_VSSIO}
set pad_ring_nets {VDD POWER VSS GROUND VDDIO POWER VSSIO GROUND}

proc configure_tracks_and_routing {} {
    foreach {layer x_pitch y_pitch} {
        metal1  0.19  0.14
        metal2  0.19  0.14
        metal3  0.19  0.14
        metal4  0.28  0.28
        metal5  0.28  0.28
        metal6  0.28  0.28
        metal7  0.8   0.8
        metal8  0.8   0.8
        metal9  1.6   1.6
        metal10 1.6   1.6
    } {
        make_tracks $layer -x_offset 0.095 -x_pitch $x_pitch -y_offset 0.07 -y_pitch $y_pitch
    }
    set_routing_layers -signal metal2-metal6 -clock metal3-metal6
    set_wire_rc -signal -layer metal3
    set_wire_rc -clock -layer metal5
}

proc place_platform_pins {} {
    place_pins -hor_layers metal3 -ver_layers metal2
}

proc create_platform_power_grid {{core_ring 0}} {
    add_global_connection -net VDD -pin_pattern {^VDD$} -power
    add_global_connection -net VSS -pin_pattern {^VSS$} -ground
    global_connect
    set_voltage_domain -name CORE -power VDD -ground VSS
    if {$core_ring} {
        # A packaged die: a core ring fed from the VDD/VSS bond pads.
        define_pdn_grid -name grid -voltage_domains CORE
        add_pdn_ring -grid grid -layers {metal5 metal4} -widths 5.0 -spacings 2.0 \
            -core_offsets 4.0 -connect_to_pads
        set extend -extend_to_core_ring
    } else {
        define_pdn_grid -name grid -voltage_domains CORE -pins metal5
        set extend {}
    }
    add_pdn_stripe -grid grid -layer metal1 -width 0.17 -followpins {*}$extend
    add_pdn_stripe -grid grid -layer metal4 -width 0.56 -pitch 16.8 -offset 2.8 {*}$extend
    add_pdn_stripe -grid grid -layer metal5 -width 0.56 -pitch 16.8 -offset 2.8 {*}$extend
    add_pdn_connect -grid grid -layers {metal1 metal4}
    add_pdn_connect -grid grid -layers {metal4 metal5}
    if {[info exists ::macro_master] && $::macro_master ne ""} {
        define_pdn_grid -macro -name sram_grid -default -grid_over_pg_pins
        add_pdn_connect -grid sram_grid -layers {metal4 metal5}
    }
    pdngen
}
