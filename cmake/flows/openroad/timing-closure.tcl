source timing.tcl

puts "CLOSURE clock_count [llength [all_clocks]]"
puts "CLOSURE constraints_ok [check_setup -verbose]"
puts "CLOSURE constrained_endpoints_ok [check_setup -unconstrained_endpoints]"
foreach {check delay} {setup max hold min} {
    puts "CLOSURE ${check}_worst_slack [sta::worst_slack -$delay]"
    puts "CLOSURE ${check}_total_negative_slack [sta::total_negative_slack -$delay]"
    puts "CLOSURE ${check}_violating_endpoints [sta::endpoint_violation_count $delay]"
}
puts "CLOSURE max_slew_violations [sta::max_slew_violation_count]"
puts "CLOSURE max_capacitance_violations [sta::max_capacitance_violation_count]"
