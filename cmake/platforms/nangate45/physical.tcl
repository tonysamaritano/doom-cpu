set floorplan_site FreePDK45_38x28_10R_NP_162NW_34O
set clock_buffers {CLKBUF_X1 CLKBUF_X2 CLKBUF_X3}
set clock_root_buffer CLKBUF_X3
set power_nets {VDD VSS}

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

proc create_platform_power_grid {} {
    add_global_connection -net VDD -pin_pattern {^VDD$} -power
    add_global_connection -net VSS -pin_pattern {^VSS$} -ground
    global_connect
    set_voltage_domain -name CORE -power VDD -ground VSS
    define_pdn_grid -name grid -voltage_domains CORE -pins metal5
    add_pdn_stripe -grid grid -layer metal1 -width 0.17 -followpins
    add_pdn_stripe -grid grid -layer metal4 -width 0.56 -pitch 16.8 -offset 2.8
    add_pdn_stripe -grid grid -layer metal5 -width 0.56 -pitch 16.8 -offset 2.8
    add_pdn_connect -grid grid -layers {metal1 metal4}
    add_pdn_connect -grid grid -layers {metal4 metal5}
    if {[info exists ::macro_master] && $::macro_master ne ""} {
        define_pdn_grid -macro -name sram_grid -default -grid_over_pg_pins
        add_pdn_connect -grid sram_grid -layers {metal4 metal5}
    }
    pdngen
}
