include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/../../../cmake/designs/RiscDoomChip.cmake")

set(platform_dir "${CMAKE_CURRENT_LIST_DIR}/../../../cmake/platforms/nangate45")
set(bank_binding "${platform_dir}/sram-bank.v")
doom_cpu_add_rtl_block(
    NAME nangate_sram
    SOURCES "${bank_binding}" "${platform_dir}/fakeram45_1024x32-sim.v"
)
doom_cpu_add_design(NAME nangate_sram ROOT nangate_sram TOP sram HDL verilog-2005 SIM_TESTS ".")
get_property(chips GLOBAL PROPERTY DOOM_CPU_CHIP_PROFILES)
set(bank_sizes "")
foreach(chip IN LISTS chips)
    get_property(bytes GLOBAL PROPERTY "DOOM_CPU_SOC.${chip}.WINDOW.SRAM0.SIZE")
    if(NOT bytes)
        message(FATAL_ERROR "Missing SRAM geometry for ${chip}")
    endif()
    math(EXPR words "${bytes} / 4")
    if(NOT words IN_LIST bank_sizes)
        list(APPEND bank_sizes ${words})
        doom_cpu_add_design_config(
            DESIGN nangate_sram
            NAME words-${words}
            PARAMETERS WORDS=${words}
        )
    endif()
endforeach()
