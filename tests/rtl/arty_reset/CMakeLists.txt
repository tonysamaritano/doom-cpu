add_executable(arty_reset_test main.cpp)
target_link_libraries(arty_reset_test PRIVATE ${model_target})
target_include_directories(arty_reset_test PRIVATE ../../../sim/common)
