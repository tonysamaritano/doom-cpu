add_executable(arty_e1m1_sim main.cpp)
target_link_libraries(arty_e1m1_sim PRIVATE ${model_target})
target_include_directories(arty_e1m1_sim PRIVATE ../common)
set(simulate_lcd 0)
if("ENABLE_LCD=1" IN_LIST design_PARAMETERS)
    set(simulate_lcd 1)
endif()
target_compile_definitions(
    arty_e1m1_sim
    PRIVATE
        "SIMULATE_LCD=${simulate_lcd}"
        "CPU_MHZ=${ARTY_E1M1_MHZ}"
        "GFX_DIVIDE=${ARTY_E1M1_GFX_DIVIDE}"
        "IMAGE_SIZE=${ARTY_E1M1_IMAGE_SIZE}"
        "DDR_BASE=${ARTY_E1M1_DDR_BASE}"
)
foreach(parameter IN LISTS design_PARAMETERS)
    if(parameter MATCHES "^(UART_CLKS_PER_BIT|RESET_PC)=")
        target_compile_definitions(arty_e1m1_sim PRIVATE "${parameter}")
    endif()
endforeach()
