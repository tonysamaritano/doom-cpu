add_executable(arty_a7_test arty_a7_test.cpp)
target_link_libraries(arty_a7_test PRIVATE arty_a7_model)
add_test(NAME arty_a7.boot COMMAND arty_a7_test WORKING_DIRECTORY "${DOOM_CPU_SIM_ROM_DIR}")
