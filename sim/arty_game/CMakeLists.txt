add_executable(arty_game_sim main.cpp)
target_link_libraries(arty_game_sim PRIVATE ${model_target})
target_include_directories(arty_game_sim PRIVATE ../common)
set(simulate_lcd 0)
if("ENABLE_LCD=1" IN_LIST design_PARAMETERS)
    set(simulate_lcd 1)
endif()
target_compile_definitions(
    arty_game_sim
    PRIVATE
        "SIMULATE_LCD=${simulate_lcd}"
        "CPU_MHZ=${ARTY_GAME_MHZ}"
        "GFX_DIVIDE=${ARTY_GAME_GFX_DIVIDE}"
        "IMAGE_SIZE=${ARTY_GAME_IMAGE_SIZE}"
        "DDR_BASE=${ARTY_GAME_DDR_BASE}"
)
foreach(parameter IN LISTS design_PARAMETERS)
    if(parameter MATCHES "^(UART_CLKS_PER_BIT|RESET_PC)=")
        target_compile_definitions(arty_game_sim PRIVATE "${parameter}")
    endif()
endforeach()
