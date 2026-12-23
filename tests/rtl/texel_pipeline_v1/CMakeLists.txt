find_package(Python3 REQUIRED COMPONENTS Interpreter)
add_executable(texel_pipeline_v1_test pipeline_test.cpp)
target_link_libraries(texel_pipeline_v1_test PRIVATE texel_pipeline_v1_model)
target_include_directories(texel_pipeline_v1_test PRIVATE "${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}")

set(coverage "${CMAKE_CURRENT_BINARY_DIR}/coverage")
file(MAKE_DIRECTORY "${coverage}")
set(coverage_inputs "")
foreach(
    case
    IN
    ITEMS mmio ordered reset planes walls mixed captured data-toggle
)
    list(APPEND coverage_inputs "${coverage}/${case}.dat")
    add_test(
        NAME texel_pipeline_v1.${case}
        COMMAND texel_pipeline_v1_test ${case} "${coverage}/${case}.dat"
    )
    list(APPEND coverage_inputs "${coverage}/${case}-write-ack.dat")
    add_test(
        NAME texel_pipeline_v1.write_ack.${case}
        COMMAND texel_pipeline_v1_test ${case} "${coverage}/${case}-write-ack.dat" --write-ack
    )
    set_tests_properties(
        texel_pipeline_v1.${case}
        texel_pipeline_v1.write_ack.${case}
        PROPERTIES FIXTURES_SETUP texel_pipeline_v1_coverage
    )
endforeach()

set(wrapper "${CMAKE_CURRENT_LIST_DIR}/../../../rtl/peripherals/texel/texel_pipeline_v1.v")
set(access "${CMAKE_CURRENT_LIST_DIR}/../../../rtl/peripherals/texel/texel_pipeline_v1_access.v")
set(setup "${CMAKE_CURRENT_LIST_DIR}/../../../rtl/peripherals/texel/texel_setup.v")
set(exclusions "")
# mmio_responses proves that both status buses reserve bits 5–7 and 9–31.
set(reserved_status_bits 5 6 7)
foreach(bit RANGE 9 31)
    list(APPEND reserved_status_bits "${bit}")
endforeach()
foreach(bit IN LISTS reserved_status_bits)
    foreach(signal IN ITEMS status mmio_rsp_data)
        list(APPEND exclusions --stable-bit "${wrapper}" "${signal}[${bit}]")
    endforeach()
endforeach()
# The setup state induction proves the defensive recovery branch unreachable.
list(
    APPEND exclusions
    --unreachable-point
    "${setup}"
    "Invalid setup state recovery."
    line
    case
)

# Accepted SRAM requests occupy the configured 512 KiB window. The pixel
# side always presents aligned words. The setup address may cross the window
# endpoint on its synthetic, nonrequest scan column, or carry the fixed-light
# flag while bypassing a table read. Keep coverage on those observable bits.
foreach(bit RANGE 19 31)
    if(NOT bit EQUAL 28)
        foreach(signal IN ITEMS sram_req_addr pixel_req_addr)
            list(APPEND exclusions --stable-bit "${wrapper}" "${signal}[${bit}]")
        endforeach()
        if(NOT bit EQUAL 19)
            list(APPEND exclusions --stable-bit "${wrapper}" "setup_req_addr[${bit}]")
        endif()
    endif()
endforeach()
foreach(bit RANGE 0 1)
    foreach(signal IN ITEMS sram_req_addr pixel_req_addr)
        list(APPEND exclusions --stable-bit "${wrapper}" "${signal}[${bit}]")
    endforeach()
endforeach()
list(APPEND exclusions --stable-bit "${wrapper}" "setup_req_addr[1]")
foreach(bit RANGE 0 7)
    list(
        APPEND exclusions
        --unreachable-point
        "${wrapper}"
        "wire [31 : 0] legacy_cmap_last ="
        toggle
        "legacy_cmap_last[${bit}]:1->0"
    )
endforeach()

include("${CMAKE_CURRENT_LIST_DIR}/SetupCoverage.cmake")

add_test(
    NAME texel_pipeline_v1.coverage
    COMMAND
        "${Python3_EXECUTABLE}" "${CMAKE_CURRENT_LIST_DIR}/../check_coverage.py" "${coverage}"
        ${coverage_inputs} --rtl-sources "${wrapper}" "${access}" "${setup}" --require-kinds line
        branch expr fsm_state fsm_arc toggle ${exclusions}
)
set_tests_properties(
    texel_pipeline_v1.coverage
    PROPERTIES FIXTURES_REQUIRED "texel_pipeline_v1_coverage;texel_pipeline_v1_proven_coverage"
)
