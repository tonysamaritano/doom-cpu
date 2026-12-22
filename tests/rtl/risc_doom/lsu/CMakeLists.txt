find_package(Python3 REQUIRED COMPONENTS Interpreter)
add_executable(risc_doom_lsu_test lsu_test.cpp)
target_link_libraries(risc_doom_lsu_test PRIVATE risc_doom_lsu_model)

foreach(knob IN ITEMS LOAD_BYPASS LSU_OFFER)
    target_compile_definitions(
        risc_doom_lsu_test
        PRIVATE "TEST_UARCH_${knob}=$<NOT:$<IN_LIST:${knob}=0,${design_PARAMETERS}>>"
    )
endforeach()
set(test_prefix risc_doom.lsu)
if(NOT DOOM_CPU_SIM_CONFIG STREQUAL default)
    string(APPEND test_prefix ".${DOOM_CPU_SIM_CONFIG}")
endif()

set(coverage_dir "${CMAKE_CURRENT_BINARY_DIR}/coverage")
file(MAKE_DIRECTORY "${coverage_dir}")
add_test(NAME ${test_prefix}.protocol COMMAND risc_doom_lsu_test "${coverage_dir}/lsu.dat")
set_tests_properties(${test_prefix}.protocol PROPERTIES FIXTURES_SETUP ${test_prefix}.data)
# The LSU proof asserts req_addr equals the aligned word address on every offer.
# The byte mask carries the lane selection, so req_addr[1:0] never toggles.
add_test(
    NAME ${test_prefix}.coverage
    COMMAND
        "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/../../check_coverage.py"
        "${coverage_dir}" "${coverage_dir}/lsu.dat" --rtl-sources ${design_SOURCES} --stable-bit
        "${design_SOURCES}" "req_addr[0]" --stable-bit "${design_SOURCES}" "req_addr[1]"
)
set_tests_properties(${test_prefix}.coverage PROPERTIES FIXTURES_REQUIRED ${test_prefix}.data)
