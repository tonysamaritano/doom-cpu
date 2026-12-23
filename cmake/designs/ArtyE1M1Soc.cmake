include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/ArtyE1M1Map.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/ArtyCache.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/ArtyGraphics.cmake")

get_property(arty_core_blocks GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${ARTY_E1M1_CPU}.BLOCKS")
get_property(arty_core_defines GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${ARTY_E1M1_CPU}.DEFINES")
doom_cpu_add_rtl_block(
    NAME arty_e1m1_soc
    SOURCES "../../rtl/soc/arty_e1m1_soc.v" "../../rtl/soc/arty_perf.v"
    DEPENDS ${arty_core_blocks} arty_cache arty_graphics sram uart
)
doom_cpu_add_design(NAME arty_e1m1_soc ROOT arty_e1m1_soc TOP arty_e1m1_soc HDL verilog-2005)
set(ARTY_E1M1_BAUD 500000)
set(ARTY_E1M1_MHZ 65)
set(ARTY_E1M1_GFX_DIVIDE 40)
set(arty_map "DDR_BASE=${ARTY_E1M1_DDR_BASE}")
foreach(
    pair
    IN
    ITEMS SCRATCH:SRAM0 GRAPHICS:GRAPHICS UART:UART0 PERF:PERF TP1:TP1
)
    string(REPLACE ":" ";" fields "${pair}")
    list(GET fields 0 name)
    list(GET fields 1 id)
    if(name STREQUAL "SCRATCH")
        set(profile rd32imd-arty-boot)
    else()
        set(profile rd32imd-e1m1-tp1)
    endif()
    get_property(base GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.WINDOW.${id}.BASE")
    list(APPEND arty_map "${name}_BASE=${base}")
endforeach()
get_property(lcd_base GLOBAL PROPERTY "DOOM_CPU_SOC.rd32imd-demo1-lcd.WINDOW.LCD.BASE")
list(APPEND arty_map "LCD_BASE=${lcd_base}")
math(EXPR cpu_hz "${ARTY_E1M1_MHZ} * 1000000")
math(EXPR uart_divider "${cpu_hz} / ${ARTY_E1M1_BAUD}")
function(_doom_cpu_e1m1_model config reset_pc)
    doom_cpu_add_design_config(
        DESIGN arty_e1m1_soc
        NAME ${config}
        ROM_PROFILE rd32imd-arty-boot
        DEFINES ${arty_core_defines}
        PARAMETERS
            ${arty_map}
            CLOCK_HZ=${cpu_hz}
            UART_CLKS_PER_BIT=${uart_divider}
            RESET_PC=${reset_pc}
            ${ARGN}
    )
endfunction()
_doom_cpu_e1m1_model(boot 0)
_doom_cpu_e1m1_model(game ${ARTY_E1M1_DDR_BASE})

_doom_cpu_e1m1_model(small ${ARTY_E1M1_DDR_BASE} I_INDEX_BITS=7)
_doom_cpu_e1m1_model(lcd ${ARTY_E1M1_DDR_BASE} ENABLE_LCD=1)
