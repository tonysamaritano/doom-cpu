add_executable(arty_e1m1_sim main.cpp)
target_link_libraries(arty_e1m1_sim PRIVATE ${model_target})
target_include_directories(arty_e1m1_sim PRIVATE ../common)
target_compile_definitions(
    arty_e1m1_sim
    PRIVATE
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
