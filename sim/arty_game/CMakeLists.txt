add_executable(arty_game_sim main.cpp)
target_link_libraries(arty_game_sim PRIVATE ${model_target})
if("CACHED_CONSOLE" IN_LIST design_DEFINES)
    target_compile_definitions(arty_game_sim PRIVATE CACHED_CONSOLE)
endif()
if("CACHED_ETHERNET" IN_LIST design_DEFINES)
    target_compile_definitions(arty_game_sim PRIVATE CACHED_ETHERNET)
endif()
if("CACHED_SD" IN_LIST design_DEFINES)
    target_compile_definitions(arty_game_sim PRIVATE CACHED_SD)
endif()
if("CACHED_POWER" IN_LIST design_DEFINES)
    target_compile_definitions(arty_game_sim PRIVATE CACHED_POWER)
endif()
if("CACHED_FLASH" IN_LIST design_DEFINES)
    if("CACHED_ETHERNET" IN_LIST design_DEFINES AND NOT "CACHED_STREAM" IN_LIST design_DEFINES)
        set(slot_offset ${ARTY_NET_FLASH_OFFSET})
    else()
        set(slot_offset ${ARTY_FLASH_OFFSET})
    endif()
    target_compile_definitions(
        arty_game_sim
        PRIVATE CACHED_FLASH FLASH_OFFSET=${slot_offset} FLASH_BYTES=${ARTY_FLASH_BYTES}
    )
endif()
target_include_directories(arty_game_sim PRIVATE ../common "${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}")
set(simulate_lcd 0)
get_property(tp1_base GLOBAL PROPERTY DOOM_CPU_MMIO.tp1.FIRST)
get_property(graphics_base GLOBAL PROPERTY DOOM_CPU_MMIO.graphics.FIRST)
if("CACHED_TFT" IN_LIST design_DEFINES)
    target_compile_definitions(arty_game_sim PRIVATE CACHED_TFT)
endif()
if("CACHED_STREAM" IN_LIST design_DEFINES)
    target_compile_definitions(arty_game_sim PRIVATE CACHED_STREAM)
elseif("ENABLE_LCD=1" IN_LIST design_PARAMETERS)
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
    if(parameter MATCHES "^(UART0_BAUD|RESET_PC|INPUTS_BITS)=")
        target_compile_definitions(arty_game_sim PRIVATE "${parameter}")
    endif()
endforeach()
