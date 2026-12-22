add_library(rd32-sim-io STATIC display.cpp)
target_compile_features(rd32-sim-io PUBLIC cxx_std_17)
target_include_directories(rd32-sim-io PUBLIC "${CMAKE_CURRENT_SOURCE_DIR}")

if(APPLE)
    enable_language(OBJCXX)
    find_library(RD32I_APPKIT_FRAMEWORK AppKit REQUIRED)
    add_library(rd32-sim-window STATIC framebuffer_window.mm)
    target_compile_definitions(rd32-sim-window PUBLIC RD32I_FRAMEBUFFER_WINDOW)
    set_target_properties(
        rd32-sim-window
        PROPERTIES OBJCXX_STANDARD 17 OBJCXX_STANDARD_REQUIRED YES
    )
    target_compile_options(rd32-sim-window PRIVATE -fobjc-arc)
    target_link_libraries(rd32-sim-window PUBLIC rd32-sim-io PRIVATE "${RD32I_APPKIT_FRAMEWORK}")
endif()
