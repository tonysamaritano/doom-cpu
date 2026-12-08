block()
    doom_cpu_resolve_design(texel_pipeline default pipeline)
    ExternalProject_Get_Property(yosys INSTALL_DIR)
    set(proof_dir "${PROJECT_BINARY_DIR}/targets/texel-pipeline-proof")
    set(options "")
    foreach(directory IN LISTS pipeline_INCLUDE_DIRS)
        string(APPEND options " -I${directory}")
    endforeach()
    string(JOIN "\" \"" sources ${pipeline_SOURCES})
    set(properties "${CMAKE_CURRENT_LIST_DIR}/texel_pipeline_properties.svh"
        "${CMAKE_CURRENT_LIST_DIR}/texel_cache_ownership.svh")
    file(CONFIGURE OUTPUT "${proof_dir}/run.ys" CONTENT
        "read_verilog -formal -sv -DTEXEL_PIPELINE_FORMAL -Itests/rtl/texel_pipeline @options@ \"@sources@\"
prep -top texel_pipeline -flatten
async2sync
chformal -lower
memory_map
opt -full
sat -verify -set-assumes -prove-asserts -seq 2 -tempinduct -maxsteps 12 -timeout 90
" @ONLY)
    set(proof_command "${INSTALL_DIR}/bin/yosys" -Q -T -q
        -l "${proof_dir}/proof.log" "${proof_dir}/run.ys")
    add_custom_target(texel-pipeline-proof
        COMMAND ${proof_command}
        DEPENDS yosys ${pipeline_SOURCES} ${pipeline_HEADERS} ${properties}
        WORKING_DIRECTORY "${PROJECT_SOURCE_DIR}"
        VERBATIM)
    add_test(NAME texel_pipeline.proof COMMAND ${proof_command})
    set_tests_properties(texel_pipeline.proof PROPERTIES FIXTURES_SETUP texel_pipeline_proven_coverage
        WORKING_DIRECTORY "${PROJECT_SOURCE_DIR}")
endblock()
