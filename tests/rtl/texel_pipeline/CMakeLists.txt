find_package(Python3 REQUIRED COMPONENTS Interpreter)
add_executable(texel_pipeline_test pipeline_test.cpp)
target_link_libraries(texel_pipeline_test PRIVATE texel_pipeline_model)
target_include_directories(texel_pipeline_test PRIVATE "${DOOM_CPU_TEXEL_PIPELINE_REG_DIR}")
set(coverage "${CMAKE_CURRENT_BINARY_DIR}/coverage")
file(MAKE_DIRECTORY "${coverage}")
foreach(case IN ITEMS span column queue access random)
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
# fixed_address_bits proves zero extension of the 12-bit span and 7-bit column offsets.
foreach(bit RANGE 12 31)
    list(APPEND coverage_exclusions --stable-bit "${source}" "span_spot[${bit}]")
endforeach()
foreach(bit RANGE 7 31)
    list(APPEND coverage_exclusions --stable-bit "${source}" "column_spot[${bit}]")
endforeach()

# command_geometry proves the default stride (320) or span step (1), the
# zero-extended span count and the 64-byte alignment of the column delta.
set(variable_dest_step_bits 0 6 8)
foreach(bit RANGE 0 31)
    if(NOT bit IN_LIST variable_dest_step_bits)
        list(APPEND coverage_exclusions --stable-bit "${source}" "dest_step[${bit}]")
    endif()
endforeach()
foreach(bit RANGE 32 40)
    list(APPEND coverage_exclusions --stable-bit "${source}" "span_dest_delta[${bit}]")
endforeach()
foreach(bit RANGE 0 5)
    list(APPEND coverage_exclusions --stable-bit "${source}" "column_dest_delta[${bit}]")
endforeach()

# command_geometry proves the source last-byte offset is 4095 or 127. The
# common low bits stay high after initialization and bits 12 to 31 stay low.
foreach(bit RANGE 0 6)
    list(APPEND coverage_exclusions --unreachable-point "${source}"
        "wire [31 : 0] source_last_offset =" toggle "source_last_offset[${bit}]:1->0")
endforeach()
foreach(bit RANGE 12 31)
    list(APPEND coverage_exclusions --stable-bit "${source}" "source_last_offset[${bit}]")
endforeach()

# fixed_address_bits proves the page endpoint's low bits stay high after
# initialization. Verilator counts their initial rising transitions.
foreach(bit RANGE 0 7)
    list(APPEND coverage_exclusions --unreachable-point "${source}"
        "wire [31 : 0] cmap_last =" toggle "cmap_last[${bit}]:1->0")
endforeach()

add_test(NAME texel_pipeline.coverage
    COMMAND "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_LIST_DIR}/../check_coverage.py"
        "${coverage}" "${coverage}/span.dat" "${coverage}/column.dat" "${coverage}/queue.dat"
        "${coverage}/access.dat" "${coverage}/random.dat"
        --rtl-sources "${source}" ${coverage_exclusions})
set_tests_properties(texel_pipeline.coverage PROPERTIES
    FIXTURES_REQUIRED "texel_pipeline_coverage;texel_pipeline_proven_coverage")
