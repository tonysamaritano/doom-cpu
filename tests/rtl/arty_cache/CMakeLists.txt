add_executable(arty_cache_test cache_test.cpp)
target_link_libraries(arty_cache_test PRIVATE "${model_target}")
add_test(NAME arty_cache.regression COMMAND arty_cache_test)
