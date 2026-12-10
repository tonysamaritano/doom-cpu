# Chip-level floorplan algorithms shared by every packaged design: the bond pad
# ring (OpenROAD's ICeWall `pad` commands) and fixed decoration macros. The
# platform names the pad masters; the design supplies pad order and positions.

# rows: dict of IO_SOUTH/IO_EAST/IO_NORTH/IO_WEST to ordered instance names,
#       left to right on south/north and bottom to top on west/east.
# supplies: dict of supply pad instance name to supply net. These pads are not
#       in the netlist; they are created here from the platform's supply masters.
proc place_pad_ring {offset rows supplies} {
    set block [ord::get_db_block]
    set db [ord::get_db]
    foreach {name net} $supplies {
        set master [$db findMaster [dict get $::pad_supply_masters $net]]
        if {$master eq "NULL"} { error "No supply pad master for $net" }
        odb::dbInst_create $block $master $name
    }
    foreach {net use} $::pad_ring_nets {
        if {[$block findNet $net] eq "NULL"} {
            set created [odb::dbNet_create $block $net]
            $created setSpecial
            $created setSigType $use
        }
        add_global_connection -net $net -pin_pattern "^${net}\$" [string tolower -$use]
    }

    # Rows name RTL pad instances; the platform cell sits inside each one
    # (pad_clk.io), or is the instance itself for created supply pads.
    set cells [dict create]
    foreach inst [$block getInsts] {
        if {[string match PAD* [[$inst getMaster] getType]]} {
            set name [string map {\\ {}} [$inst getName]]
            dict set cells [regsub {\.[^.]+$} $name {}] [$inst getName]
            dict set cells $name [$inst getName]
        }
    }
    make_io_sites -horizontal_site $::pad_site -vertical_site $::pad_site \
        -corner_site $::pad_corner_site -offset $offset
    set placed {}
    dict for {row names} $rows {
        set row_cells {}
        foreach name $names {
            if {![dict exists $cells $name]} { error "Pad $name in $row is not a pad instance" }
            set cell [dict get $cells $name]
            if {[lsearch -exact $placed $cell] >= 0} { error "Pad $name is listed twice" }
            lappend placed $cell
            lappend row_cells $cell
        }
        place_pads -row $row {*}$row_cells
    }
    # Every pad in the netlist must have a place in the ring.
    foreach inst [$block getInsts] {
        if {[string match PAD* [[$inst getMaster] getType]] && [lsearch -exact $placed [$inst getName]] < 0} {
            error "Pad [$inst getName] has no place in the ring"
        }
    }
    place_corners $::pad_corner
    dict for {row names} $rows {
        place_io_fill -row $row {*}$::pad_fillers
    }
    # Name the ring buses after their supplies before abutment joins them.
    global_connect
    connect_by_abutment
    # The bond pads are the package terminals: place_bondpad gives each port
    # its pin on the bond pad, so place_io_terminals would add a second one.
    place_bondpad -bond $::pad_bond -offset $::pad_bond_offset $placed
    remove_io_rows
    global_connect
}

# Place a macro that is not in the netlist, such as silicon art or a seal ring,
# and keep the listed routing layers clear beneath its boundary.
proc place_decoration {master name x y {orient R0} {keepout_layers {}}} {
    set block [ord::get_db_block]
    set lib_master [[ord::get_db] findMaster $master]
    if {$lib_master eq "NULL"} { error "Unknown decoration master $master" }
    set inst [odb::dbInst_create $block $lib_master $name]
    set dbu [$block getDbUnitsPerMicron]
    $inst setOrient $orient
    $inst setLocation [expr {round($x * $dbu)}] [expr {round($y * $dbu)}]
    $inst setPlacementStatus FIRM
    set box [$inst getBBox]
    foreach layer $keepout_layers {
        odb::dbObstruction_create $block [[$block getTech] findLayer $layer] \
            [$box xMin] [$box yMin] [$box xMax] [$box yMax]
    }
    return $inst
}
