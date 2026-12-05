foreach lef [split $::env(LEF_FILES) "\n"] {
    read_lef $lef
}
foreach lib [split $::env(LIBERTY_FILE) "\n"] { read_liberty $lib }
read_verilog $::env(MAPPED_NETLIST)
link_design $::env(DESIGN_TOP)
set block [ord::get_db_block]
if {[$block getName] ne $::env(DESIGN_TOP)} {
    error "Linked block does not match requested top $::env(DESIGN_TOP)"
}
set masters [dict create]
foreach inst [$block getInsts] {
    dict set masters [[$inst getMaster] getName] 1
}
foreach master [dict keys $masters] {
    if {[llength [get_lib_cells -quiet */$master]] == 0} {
        error "No Liberty timing model for instantiated cell $master"
    }
}
puts "Linked [$block getName]: [llength [$block getInsts]] instances, [dict size $masters] cell types, [llength [$block getBTerms]] ports."
