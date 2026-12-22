find_package(Python3 REQUIRED COMPONENTS Interpreter)
foreach(test IN ITEMS platform_cache package_retry timing_receipt timing_retry)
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
