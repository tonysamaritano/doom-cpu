include(../PeripheralTests.cmake)
set(case packets)
if("ENABLE_DMA=1" IN_LIST design_PARAMETERS)
    set(case stream)
endif()
add_peripheral_regression(mii_mac_test mii_mac_test.cpp mii_mac_model mii_mac.${case})

# Run the identical wire checks against a RAM with undefined collision data.
# Keep the normal model and its coverage independent of the test double.
get_property(ram GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.dual_clock_ram.SOURCES)
set(sources ${design_SOURCES})
list(REMOVE_ITEM sources "${ram}")
add_executable(mii_mac_poison mii_mac_test.cpp)
verilate(mii_mac_poison
    COVERAGE
    TOP_MODULE "${design_TOP}"
    PREFIX "V${design_TOP}"
    SOURCES ${sources} "${CMAKE_CURRENT_LIST_DIR}/dual_clock_ram.v"
    VERILATOR_ARGS ${verilator_options}
)
target_compile_features(mii_mac_poison PRIVATE cxx_std_17)
if(case STREQUAL "stream")
    target_compile_definitions(mii_mac_test PRIVATE CACHED_STREAM)
    target_compile_definitions(mii_mac_poison PRIVATE CACHED_STREAM)
endif()
add_test(
    NAME mii_mac.${case}.overlap
    COMMAND
        "${CMAKE_COMMAND}" "-DBENCH=$<TARGET_FILE:mii_mac_poison>"
        "-DDMA=$<STREQUAL:${case},stream>" -P "${CMAKE_CURRENT_LIST_DIR}/CheckPoison.cmake"
)
