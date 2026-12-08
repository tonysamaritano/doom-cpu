find_package(Python3 REQUIRED COMPONENTS Interpreter)
add_executable(risc_doom_fetch_test fetch_test.cpp)
target_link_libraries(risc_doom_fetch_test PRIVATE risc_doom_fetch_model)

set(coverage_dir "${CMAKE_CURRENT_BINARY_DIR}/coverage")
file(MAKE_DIRECTORY "${coverage_dir}")
add_test(NAME risc_doom.fetch.protocol
    COMMAND risc_doom_fetch_test "${coverage_dir}/fetch.dat")
set_tests_properties(risc_doom.fetch.protocol PROPERTIES FIXTURES_SETUP fetch_coverage)
# Fetch PCs stay four-byte aligned across reset, sequential fetch and redirects.
foreach(pc IN ITEMS req_addr out_pc held_pc delivery_pc next_pc)
    foreach(bit IN ITEMS 0 1)
        list(APPEND alignment_checks --stable-bit "${design_SOURCES}" "${pc}[${bit}]")
    endforeach()
endforeach()
add_test(NAME risc_doom.fetch.coverage
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_SOURCE_DIR}/../../check_coverage.py"
        "${coverage_dir}" "${coverage_dir}/fetch.dat" --rtl-sources ${design_SOURCES} ${alignment_checks})
set_tests_properties(risc_doom.fetch.coverage PROPERTIES FIXTURES_REQUIRED fetch_coverage)
