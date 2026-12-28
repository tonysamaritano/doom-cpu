include_guard(GLOBAL)

function(doom_cpu_add_yosys_proof target test script)
    cmake_parse_arguments(PARSE_ARGV 3 PROOF "" "COMMENT" "DEPENDS")
    ExternalProject_Get_Property(yosys INSTALL_DIR)
    cmake_path(GET script PARENT_PATH directory)
    set(stamp "${directory}/proved")
    set(log "${directory}/proof.log")
    add_custom_command(
        OUTPUT "${stamp}"
        COMMAND "${CMAKE_COMMAND}" -E rm -f "${stamp}"
        COMMAND "${INSTALL_DIR}/bin/yosys" -Q -T -q -t -l "${log}" "${script}"
        COMMAND "${CMAKE_COMMAND}" -E touch "${stamp}"
        BYPRODUCTS "${log}"
        WORKING_DIRECTORY "${PROJECT_SOURCE_DIR}"
        DEPENDS yosys "${INSTALL_DIR}/bin/yosys" "${script}" ${PROOF_DEPENDS}
        COMMENT "${PROOF_COMMENT}"
        VERBATIM
    )
    add_custom_target("${target}" DEPENDS "${stamp}")
    set_property(GLOBAL APPEND PROPERTY DOOM_CPU_RTL_PROOFS "${target}")
    set_property(GLOBAL APPEND PROPERTY DOOM_CPU_RTL_PROOF_LOGS "${log}")
    if(BUILD_TESTING)
        add_test(
            NAME "${test}"
            COMMAND "${CMAKE_COMMAND}" --build "${PROJECT_BINARY_DIR}" --target "${target}"
        )
        set_tests_properties("${test}" PROPERTIES LABELS rtl-ci RESOURCE_LOCK doom_cpu_proof_build)
    endif()
endfunction()
