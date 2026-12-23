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

set(ARTY_A7_CLOCK_MHZ 25)
block()
    foreach(field IN ITEMS DEPENDS DEFINES PARAMETERS)
        get_property(
            ${field}
            GLOBAL
            PROPERTY "DOOM_CPU_DESIGN.risc_doom_soc.CONFIG.rd32i-base.${field}"
        )
    endforeach()
    # The board derives the serial divider from the PLL output and the baud rate.
    list(FILTER PARAMETERS EXCLUDE REGEX "^UART0_CLKS_PER_BIT=")
    doom_cpu_add_design_config(
        DESIGN arty_a7
        NAME rd32i-base
        DEPENDS ${DEPENDS}
        DEFINES ${DEFINES}
        PARAMETERS ${PARAMETERS} "CLOCK_MHZ=${ARTY_A7_CLOCK_MHZ}"
    )
endblock()
