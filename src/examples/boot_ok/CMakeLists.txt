add_executable(boot_ok_sim main.cpp)
target_link_libraries(boot_ok_sim PRIVATE boot_ok_model)
if(BUILD_TESTING)
    add_test(NAME boot_ok.uart COMMAND "${CMAKE_COMMAND}"
        "-DSIM=$<TARGET_FILE:boot_ok_sim>" -P "${CMAKE_CURRENT_SOURCE_DIR}/check_output.cmake")
endif()
