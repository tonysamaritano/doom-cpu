read_liberty library.lib
read_liberty macro.lib
read_db layout.odb
read_sdc constraints.sdc
set_propagated_clock [all_clocks]
extract_parasitics -ext_model_file rcx_patterns.rules
write_spef design.spef
read_spef design.spef
check_setup -verbose
report_units
report_design_area

# At the core boundary a macro read launches an input, and a macro write
# captures an output. Keep these paths visible alongside the external ports.
set banks [get_cells {instruction_sram data_sram}]
set flops {}
foreach cell [all_registers] {
    if {[get_property $cell ref_name] ne "fakeram45_512x64"} { lappend flops $cell }
}
set external [get_ports {reset irq_external imem_req_ready imem_rsp_valid dmem_req_ready dmem_req_can_fault dmem_rsp_valid dmem_rsp_fault}]
if {[llength $banks] != 2 || ![llength $flops]} { error "Incomplete core or SRAM timing model" }
if {[llength $external] + 1 != [llength [all_inputs]]} { error "Missing synchronous input budget" }
set inputs [concat $external $banks]
set outputs [concat [all_outputs] $banks]
set period [get_property [get_clocks core_clock] period]
foreach {group selectors} [list reg_reg [list -from $flops -to $flops] \
        input_reg [list -from $inputs -to $flops] reg_output [list -from $flops -to $outputs] \
        macro_read [list -from $banks -to $flops] macro_write [list -from $flops -to $banks] \
        overall {}] {
    puts "GROUP $group"
    set paths [find_timing_paths -path_delay max {*}$selectors]
    if {![llength $paths]} { error "Missing constrained paths for $group" }
    set slack [get_property [lindex $paths 0] slack]
    puts "CHAR $group period $period slack $slack achieved [expr {$period - $slack}]"
    report_checks -path_delay max {*}$selectors -format full_clock_expanded -digits 4
}
report_checks -path_delay min -format full_clock_expanded -digits 4
report_worst_slack -min
report_check_types -max_slew -max_capacitance -violators
