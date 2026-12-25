add_executable(arty_game_sim main.cpp)
target_link_libraries(arty_game_sim PRIVATE ${model_target})
target_include_directories(arty_game_sim PRIVATE ../common "${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}")
set(simulate_lcd 0)
get_property(tp1_base GLOBAL PROPERTY DOOM_CPU_MMIO.tp1.FIRST)
get_property(graphics_base GLOBAL PROPERTY DOOM_CPU_MMIO.graphics.FIRST)
if("ENABLE_LCD=1" IN_LIST design_PARAMETERS)
    set(simulate_lcd 1)
endif()
# Keep the resolved core and simulation parameters in the binary producing the trace.
string(
    JOIN " "
    model_config
    "${design_TOP}"
    "${ARTY_GAME_CPU}"
    ${design_DEFINES}
    ${design_PARAMETERS}
    "GFX_MHZ=${CACHED_GFX_MHZ}"
    "MEMORY_PERIOD_NS=${CACHED_MEMORY_PERIOD_NS}"
)
target_compile_definitions(
    arty_game_sim
    PRIVATE
        "MODEL_CONFIG=\"${model_config}\""
        "SIMULATE_LCD=${simulate_lcd}"
        "CPU_MHZ=${CACHED_CPU_MHZ}"
        "GFX_MHZ=${CACHED_GFX_MHZ}"
        "MEMORY_PERIOD_NS=${CACHED_MEMORY_PERIOD_NS}"
        "IMAGE_SIZE=${ARTY_GAME_IMAGE_SIZE}"
        "TP1_BASE=${tp1_base}"
        "GRAPHICS_BASE=${graphics_base}"
        "DDR_BASE=${ARTY_GAME_DDR_BASE}"
)
foreach(parameter IN LISTS design_PARAMETERS)
    if(parameter MATCHES "^(UART_CLKS_PER_BIT|RESET_PC)=")
        target_compile_definitions(arty_game_sim PRIVATE "${parameter}")
    endif()
endforeach()
