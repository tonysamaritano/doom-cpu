block()
    doom_cpu_resolve_design(texel_pipeline default pipeline)
    ExternalProject_Get_Property(yosys INSTALL_DIR)
    set(proof_dir "${PROJECT_BINARY_DIR}/targets/texel-pipeline-proof")
    set(options "")
    foreach(directory IN LISTS pipeline_INCLUDE_DIRS)
        file(RELATIVE_PATH include_dir "${PROJECT_SOURCE_DIR}" "${directory}")
        string(APPEND options " -I${include_dir}")
    endforeach()
    string(JOIN "\" \"" sources ${pipeline_SOURCES})
    set(properties "${CMAKE_CURRENT_LIST_DIR}/texel_pipeline_properties.svh"
        "${CMAKE_CURRENT_LIST_DIR}/texel_cache_ownership.svh")
    # Prove order and data retention for arbitrary colormap contents. Only
    # the combinational RAM output is free; the hit selection, registered
    # color, refill, snoop, backpressure and store logic are the real RTL.
    set(checks "prep -top texel_pipeline -flatten
select -assert-count 1 texel_pipeline/w:colormaps.hit_word
cutpoint texel_pipeline/w:colormaps.hit_word
opt_clean -purge
async2sync
chformal -lower
memory_map
opt -full
sat -verify -set-assumes -prove-asserts -seq 2 -tempinduct -maxsteps 12 -timeout 240")
    # The unit test and the indexed Doom runner use different SRAM sizes.
    get_property(ram_base GLOBAL PROPERTY "DOOM_CPU_SOC.rd32imd-tp-index-bench.WINDOW.SRAM0.BASE")
    get_property(ram_size GLOBAL PROPERTY "DOOM_CPU_SOC.rd32imd-tp-index-bench.WINDOW.SRAM0.SIZE")
    math(EXPR ram_mask "0xffffffff ^ (${ram_size} - 1)")
    file(CONFIGURE OUTPUT "${proof_dir}/run.ys" CONTENT
        "read_verilog -formal -sv -DTEXEL_PIPELINE_FORMAL -Itests/rtl/texel_pipeline @options@ \"@sources@\"
design -save unit
@checks@
design -load unit
chparam -set COMBINE_SPANS 0 texel_pipeline
@checks@
design -load unit
chparam -set SRAM_BASE @ram_base@ -set SRAM_MASK @ram_mask@ texel_pipeline
@checks@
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
