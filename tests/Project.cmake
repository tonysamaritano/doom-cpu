# CTest discovers nested Verilator suites only after their builds are configured.
# Gather the test providers from their manifests, including new design variants.
get_property(simulations GLOBAL PROPERTY DOOM_CPU_TEST_SIMULATIONS)
add_executable(spi-lcd-test "${CMAKE_CURRENT_LIST_DIR}/software/spi_lcd.cpp")
target_link_libraries(spi-lcd-test PRIVATE rd32-sim-io)
set_target_properties(spi-lcd-test PROPERTIES
    RUNTIME_OUTPUT_DIRECTORY "${PROJECT_BINARY_DIR}/targets/spi-lcd-test")
add_test(NAME display.spi-lcd COMMAND spi-lcd-test)

add_executable(rd32-interpreter-test "${CMAKE_CURRENT_LIST_DIR}/software/rd32_interpreter.cpp")
target_link_libraries(rd32-interpreter-test PRIVATE rd32-machine)
add_test(NAME interpreter.runner-errors COMMAND "${CMAKE_COMMAND}"
    "-DSIM=$<TARGET_FILE:rd32-interpreter>"
    "-DWORK=${PROJECT_BINARY_DIR}/targets/rd32-interpreter/tests/runner-errors"
    -P "${CMAKE_CURRENT_LIST_DIR}/software/interpreter_errors.cmake")
set_tests_properties(interpreter.runner-errors PROPERTIES LABELS interpreter)
set_target_properties(rd32-interpreter-test PROPERTIES
    RUNTIME_OUTPUT_DIRECTORY "${PROJECT_BINARY_DIR}/targets/rd32-interpreter")
get_target_property(interpreter_profiles rd32-interpreter DOOM_CPU_PROFILES)
foreach(profile IN LISTS interpreter_profiles)
    get_property(core GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.CORE")
    get_property(enabled GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${core}.EXTENSIONS")
    set(expected_m off)
    if("m" IN_LIST enabled)
        set(expected_m on)
    endif()
    add_test(NAME interpreter.isa.${profile} COMMAND rd32-interpreter-test ${profile} ${expected_m})
    set_tests_properties(interpreter.isa.${profile} PROPERTIES LABELS interpreter)
endforeach()
add_test(NAME interpreter.profile-configuration COMMAND "${CMAKE_COMMAND}"
    "-DREPO=${PROJECT_SOURCE_DIR}"
    "-DCXX=${CMAKE_CXX_COMPILER}"
    "-DWORK=${PROJECT_BINARY_DIR}/targets/rd32-interpreter/tests/profiles"
    -P "${CMAKE_CURRENT_LIST_DIR}/cmake/InterpreterProfiles.cmake")
set_tests_properties(interpreter.profile-configuration PROPERTIES LABELS interpreter)
add_dependencies(interpreter-test-inputs rd32-interpreter-test)
add_custom_target(check-rd32-interpreter
    COMMAND "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" -L "^interpreter$"
        --no-tests=error --output-on-failure
    DEPENDS interpreter-test-inputs USES_TERMINAL VERBATIM)

add_custom_target(check-project
    COMMAND "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}"
        --output-on-failure --no-tests=error
    USES_TERMINAL VERBATIM)
add_dependencies(check-project interpreter-test-inputs ${simulations} rtl-firmware-test-inputs doom-test-inputs doom-poc-test spi-lcd-test
    check-rd32i-mc check-rd32i-link check-rd32i-codegen check-rd32i-clang
    risc-doom-core-proof risc-doom-core-rd32im-proof risc-doom-core-rd32imd-proof
    risc-doom-core-rd32imd-no-predict-proof risc-doom-core-rd32imd-redirect-next-cycle-proof
    risc-doom-core-rd32imd-data-one-proof
    risc-doom-core-rd32imd-load-registered-proof risc-doom-core-rd32imd-lsu-registered-proof
    risc-doom-core-rd32imd-load-lsu-registered-proof risc-doom-fetch-proof
    risc-doom-fetch-redirect-next-cycle-proof risc-doom-fetch-serial-proof
    risc-doom-fetch-serial-next-cycle-proof risc-doom-core-rd32imd-no-forwarding-proof
    risc-doom-core-rd32imd-serial-fetch-proof risc-doom-core-rd32imd-radix2-proof
    risc-doom-core-rd32imd-all-oldest-proof
    risc-doom-core-rd32imd-fetch-only-proof
    risc-doom-muldiv-radix2-proof risc-doom-muldiv-radix2-dfix-proof verilator)

include("${CMAKE_CURRENT_LIST_DIR}/cmake/SocLint.cmake")

include("${CMAKE_CURRENT_LIST_DIR}/physical/Tests.cmake")
add_test(NAME viewer.def-lef
    COMMAND node "${CMAKE_CURRENT_LIST_DIR}/viewer/layout.cjs" "${PROJECT_SOURCE_DIR}/tools/html/layout.js")
add_test(NAME toolchain.configure-recovery COMMAND "${CMAKE_COMMAND}"
    "-DMODULE=${PROJECT_SOURCE_DIR}/cmake/LLVM.cmake"
    "-DWORK=${PROJECT_BINARY_DIR}/tests/llvm-recovery" -P "${CMAKE_CURRENT_LIST_DIR}/cmake/LlvmBuildRecovery.cmake")

add_test(NAME viewer.circuit-activity
    COMMAND node "${CMAKE_CURRENT_LIST_DIR}/viewer/activity.mjs" "${CMAKE_COMMAND}")
