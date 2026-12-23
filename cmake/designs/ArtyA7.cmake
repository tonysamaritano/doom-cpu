include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/RiscDoomSoc.cmake")

doom_cpu_add_rtl_block(NAME arty_a7 SOURCES "../../rtl/boards/arty_a7.v" DEPENDS risc_doom_soc)
doom_cpu_add_design(
    NAME arty_a7
    ROOT arty_a7
    TOP arty_a7
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/arty_a7"
)

function(_doom_cpu_add_arty_config profile clock_mhz)
    # Multiple board clocks can use the same SoC memory map and ROM.
    set(name "${profile}")
    if(ARGC GREATER 2)
        set(name "${ARGV2}")
    endif()
    foreach(field IN ITEMS DEPENDS DEFINES PARAMETERS)
        get_property(
            ${field}
            GLOBAL
            PROPERTY "DOOM_CPU_DESIGN.risc_doom_soc.CONFIG.${profile}.${field}"
        )
    endforeach()
    # The board derives the serial divider from the PLL output and the baud rate.
    list(FILTER PARAMETERS EXCLUDE REGEX "^UART0_CLKS_PER_BIT=")
    doom_cpu_add_design_config(
        DESIGN arty_a7
        NAME ${name}
        ROM_PROFILE ${profile}
        DEPENDS ${DEPENDS}
        DEFINES ${DEFINES}
        PARAMETERS ${PARAMETERS} "CLOCK_MHZ=${clock_mhz}"
    )
endfunction()

set(ARTY_A7_CLOCK_MHZ 25)
set(ARTY_A7_RD32IMD_CLOCK_MHZ 65)
_doom_cpu_add_arty_config(rd32i-base ${ARTY_A7_CLOCK_MHZ})
_doom_cpu_add_arty_config(rd32imd-arty ${ARTY_A7_RD32IMD_CLOCK_MHZ})
_doom_cpu_add_arty_config(rd32imd-arty-tp1 ${ARTY_A7_RD32IMD_CLOCK_MHZ})
_doom_cpu_add_arty_config(rd32imd-arty-tp1 ${ARTY_A7_CLOCK_MHZ} rd32imd-arty-tp1-25)
