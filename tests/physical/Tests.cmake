find_package(Python3 REQUIRED COMPONENTS Interpreter)
include("${CMAKE_CURRENT_LIST_DIR}/Mapped.cmake")

add_test(
    NAME arty_a7.results
    COMMAND "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/check_results.py"
)
add_test(
    NAME arty_a7.packaging
    COMMAND "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/check_arty.py"
)
add_test(
    NAME arty_a7.xadc_pads
    COMMAND "${Python3_EXECUTABLE}" -I -B "${CMAKE_CURRENT_LIST_DIR}/check_xadc.py"
)
add_test(
    NAME arty_a7.pixels_host
    COMMAND "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/check_pixels.py"
)
add_test(
    NAME arty_demo1.host
    COMMAND "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/check_demo1.py"
)
add_test(
    NAME arty_demo1.frame_times
    COMMAND "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/check_frame_times.py"
)
add_test(
    NAME arty_demo1.tp1_profile
    COMMAND "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/check_tp1_profile.py"
)
add_test(
    NAME arty_game.host
    COMMAND "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/check_game.py"
)
add_test(
    NAME ddr3_host.protocol
    COMMAND "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/check_ddr3.py"
)
foreach(
    test
    IN
    ITEMS platform_cache platform_download package_retry timing_receipt timing_retry
)
    add_test(
        NAME "physical.${test}"
        COMMAND
            "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/check_recovery.py"
            "${CMAKE_COMMAND}" "${CMAKE_MAKE_PROGRAM}" "RecoveryTests.test_${test}"
    )
endforeach()
add_test(
    NAME physical.chip-inputs
    COMMAND "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/check_chip.py"
)
