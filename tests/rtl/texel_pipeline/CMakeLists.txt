find_package(Python3 REQUIRED COMPONENTS Interpreter)
add_executable(texel_pipeline_test pipeline_test.cpp)
target_link_libraries(texel_pipeline_test PRIVATE texel_pipeline_model)
target_include_directories(texel_pipeline_test PRIVATE "${DOOM_CPU_TEXEL_PIPELINE_REG_DIR}")
set(coverage "${CMAKE_CURRENT_BINARY_DIR}/coverage")
file(MAKE_DIRECTORY "${coverage}")
foreach(case IN ITEMS span queue access)
    add_test(NAME texel_pipeline.${case}
        COMMAND texel_pipeline_test ${case} "${coverage}/${case}.dat")
    set_tests_properties(texel_pipeline.${case} PROPERTIES FIXTURES_SETUP texel_pipeline_coverage)
endforeach()

set(source "${CMAKE_CURRENT_LIST_DIR}/../../../rtl/peripherals/texel/texel_pipeline.v")
set(coverage_exclusions
    # valid_mmio_write reaches only implemented register writes.
    --unreachable-point "${source}" "Guarded by legal MMIO write decode." line case
    # transaction_safety proves the sequencer's state encoding is in range.
    --unreachable-point "${source}" "Defensive recovery for invalid state encoding." line case
    # texel_response_delivery proves the SRAM returns the word on the following clock.
    --unreachable-point "${source}" "if (sram_rsp_valid)" branch else
    # map_request_ready proves that the cache can accept each new lookup immediately.
    --unreachable-point "${source}" "if (map_lookup_ready)" branch else)

# defined_status_bits restricts both status paths to bits 0 through 4 and bit 8.
foreach(signal IN ITEMS status mmio_rsp_data)
    foreach(bit IN ITEMS 5 6 7)
        list(APPEND coverage_exclusions --stable-bit "${source}" "${signal}[${bit}]")
    endforeach()
    foreach(bit RANGE 9 31)
        list(APPEND coverage_exclusions --stable-bit "${source}" "${signal}[${bit}]")
    endforeach()
endforeach()

# fixed_address_bits proves the zeros imposed by the SRAM window (mask 0xfff80000,
# base 0x10000000), 4-byte SRAM alignment, and 12-bit span texel index.
foreach(signal IN ITEMS dest source texel_addr sram_req_addr cmap_base map_read_address)
    foreach(bit RANGE 19 31)
        if(NOT bit EQUAL 28)
            list(APPEND coverage_exclusions --stable-bit "${source}" "${signal}[${bit}]")
        endif()
    endforeach()
endforeach()
foreach(bit RANGE 19 31)
    list(APPEND coverage_exclusions --stable-bit "${source}" "count[${bit}]")
endforeach()
foreach(bit RANGE 0 1)
    list(APPEND coverage_exclusions --stable-bit "${source}" "sram_req_addr[${bit}]")
endforeach()
foreach(bit RANGE 12 31)
    list(APPEND coverage_exclusions --stable-bit "${source}" "spot[${bit}]")
endforeach()
# fixed_address_bits proves the page endpoint's low bits stay high after
# initialization. Verilator counts their initial rising transitions.
foreach(bit RANGE 0 7)
    list(APPEND coverage_exclusions --unreachable-point "${source}"
        "wire [31 : 0] cmap_last =" toggle "cmap_last[${bit}]:1->0")
endforeach()

add_test(NAME texel_pipeline.coverage
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_LIST_DIR}/../check_coverage.py"
        "${coverage}" "${coverage}/span.dat" "${coverage}/queue.dat" "${coverage}/access.dat"
        --rtl-sources "${source}" ${coverage_exclusions})
set_tests_properties(texel_pipeline.coverage PROPERTIES
    FIXTURES_REQUIRED "texel_pipeline_coverage;texel_pipeline_proven_coverage")
