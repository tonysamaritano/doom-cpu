# CTest discovers nested Verilator suites only after their builds are configured.
# Gather the test providers from their manifests, including new design variants.
get_property(simulations GLOBAL PROPERTY DOOM_CPU_TEST_SIMULATIONS)
add_executable(spi-lcd-test "${CMAKE_CURRENT_LIST_DIR}/software/spi_lcd.cpp")
target_include_directories(spi-lcd-test PRIVATE "${PROJECT_SOURCE_DIR}/sim/rd32i")
target_compile_features(spi-lcd-test PRIVATE cxx_std_17)
set_target_properties(spi-lcd-test PROPERTIES
    RUNTIME_OUTPUT_DIRECTORY "${PROJECT_BINARY_DIR}/targets/spi-lcd-test")
add_test(NAME display.spi-lcd COMMAND spi-lcd-test)

add_executable(rd32-interpreter-test "${CMAKE_CURRENT_LIST_DIR}/software/rd32_interpreter.cpp")
target_link_libraries(rd32-interpreter-test PRIVATE rd32-machine)
set_target_properties(rd32-interpreter-test PROPERTIES
    RUNTIME_OUTPUT_DIRECTORY "${PROJECT_BINARY_DIR}/targets/rd32-interpreter")
foreach(profile IN ITEMS rd32i-base rd32im-base rd32im-doom)
    add_test(NAME interpreter.isa.${profile} COMMAND rd32-interpreter-test ${profile})
    set_tests_properties(interpreter.isa.${profile} PROPERTIES LABELS interpreter)
endforeach()
add_dependencies(interpreter-test-inputs rd32-interpreter-test doom-demo)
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
    risc-doom-core-proof risc-doom-core-rd32im-proof)

include("${CMAKE_CURRENT_LIST_DIR}/physical/Tests.cmake")
add_test(NAME viewer.def-lef
    COMMAND node "${CMAKE_CURRENT_LIST_DIR}/viewer/layout.cjs" "${PROJECT_SOURCE_DIR}/tools/html/layout.js")
add_test(NAME toolchain.configure-recovery COMMAND "${CMAKE_COMMAND}"
    "-DMODULE=${PROJECT_SOURCE_DIR}/cmake/LLVM.cmake"
    "-DWORK=${PROJECT_BINARY_DIR}/tests/llvm-recovery" -P "${CMAKE_CURRENT_LIST_DIR}/cmake/LlvmBuildRecovery.cmake")
