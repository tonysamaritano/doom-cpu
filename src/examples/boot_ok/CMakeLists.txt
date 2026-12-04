add_executable(boot_ok_sim main.cpp)
target_compile_definitions(boot_ok_sim PRIVATE BOOT_OK_ROM="${CMAKE_BINARY_DIR}/boot.bin")
target_link_libraries(boot_ok_sim PRIVATE ${model_target})
if(BUILD_TESTING)
    add_test(NAME boot_ok.uart COMMAND "${CMAKE_COMMAND}"
        "-DSIM=$<TARGET_FILE:boot_ok_sim>" "-DROM=${CMAKE_BINARY_DIR}/boot.bin"
        "-DEXPECTED_SHA256=4cdab38caf733ff74367d3e15be301bbe983f6df1a2c4ebf8f0529ff4f5af974"
        -P "${CMAKE_CURRENT_SOURCE_DIR}/check_output.cmake")
    add_test(NAME boot_ok.hello-world-c COMMAND "${CMAKE_COMMAND}"
        "-DSIM=$<TARGET_FILE:boot_ok_sim>" "-DROM=${CMAKE_BINARY_DIR}/hello-world-c.bin"
        "-DEXPECTED_LINE=Hello, world!" -P "${CMAKE_CURRENT_SOURCE_DIR}/check_output.cmake")
    add_test(NAME boot_ok.printf-formats COMMAND "${CMAKE_COMMAND}"
        "-DSIM=$<TARGET_FILE:boot_ok_sim>" "-DROM=${CMAKE_BINARY_DIR}/printf-formats.bin"
        "-DEXPECTED_LINE=-7 RD32I 123456789abcdef0 A 4294967297 %" -P "${CMAKE_CURRENT_SOURCE_DIR}/check_output.cmake")
    foreach(image IN ITEMS stack globals libc_strlen llvm_add llvm_calls_O0 llvm_calls_O2
            varargs_O0 varargs_O2 sram_sum_ir_O0 sram_sum_ir_O2 sram_sum_c_O0 sram_sum_c_O2)
        add_test(NAME boot_ok.${image} COMMAND "${CMAKE_COMMAND}"
            "-DSIM=$<TARGET_FILE:boot_ok_sim>" "-DROM=${CMAKE_BINARY_DIR}/${image}.bin"
            -P "${CMAKE_CURRENT_SOURCE_DIR}/check_output.cmake")
    endforeach()
endif()
