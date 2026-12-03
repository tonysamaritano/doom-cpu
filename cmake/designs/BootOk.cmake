include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomCore.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/Uart.cmake")

doom_cpu_add_rtl_block(NAME boot_ok
    SOURCES "../../rtl/examples/boot_ok/boot_ok.v"
    DEPENDS risc_doom_core uart
)
doom_cpu_add_design(NAME boot_ok ROOT boot_ok TOP boot_ok HDL verilog-2005
    SIM_APP "../../src/examples/boot_ok")
doom_cpu_add_design_config(DESIGN boot_ok NAME default)
