include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomAlu.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomDecode.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomFetch.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomLsu.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomRegfile.cmake")

doom_cpu_add_rtl_block(NAME risc_doom_core
    SOURCES "../../rtl/cores/risc_doom/risc_doom_core.v"
        "../../rtl/cores/risc_doom/risc_doom_core_ex.v" "../../rtl/cores/risc_doom/risc_doom_commit.v"
    DEPENDS risc_doom_alu risc_doom_decode risc_doom_fetch risc_doom_lsu risc_doom_regfile
)
doom_cpu_add_design(NAME risc_doom_core
    ROOT risc_doom_core
    TOP risc_doom_core
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/risc_doom/core"
)
doom_cpu_add_design_config(DESIGN risc_doom_core NAME default)
