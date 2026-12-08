# Nangate45 block boundary, ns and fF. Values for the two 32-bit memory
# response buses come from the pinned fakeram45_512x64 typical Liberty.
create_clock -name core_clock -period 2.2 [get_ports clk]
set sync [get_ports {reset irq_external imem_req_ready imem_rsp_valid dmem_req_ready dmem_req_can_fault dmem_rsp_valid dmem_rsp_fault}]
# External synchronizers and registered controller outputs share this clock.
# Budget 200 ps latest and 80 ps earliest launch at the core boundary.
set_input_delay -clock core_clock -max 0.200 $sync
set_input_delay -clock core_clock -min 0.080 $sync
set_input_transition 0.050 $sync
# SRAM address, enable, write mask and write data each drive a 5 fF pin
# with 50 ps setup and hold. Apply the same capture budget to trace ports.
set_output_delay -clock core_clock -max 0.050 [all_outputs]
set_output_delay -clock core_clock -min -0.050 [all_outputs]
set_load 5.0 [all_outputs]
