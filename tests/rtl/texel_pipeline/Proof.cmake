block()
    doom_cpu_resolve_design(texel_pipeline default pipeline)
    set(proof_dir "${PROJECT_BINARY_DIR}/targets/texel-pipeline-proof")
    set(options "")
    foreach(directory IN LISTS pipeline_INCLUDE_DIRS)
        file(RELATIVE_PATH include_dir "${PROJECT_SOURCE_DIR}" "${directory}")
        string(APPEND options " -I${include_dir}")
    endforeach()
    string(JOIN "\" \"" sources ${pipeline_SOURCES})
    set(properties
        "${CMAKE_CURRENT_LIST_DIR}/texel_pipeline_properties.svh"
        "${CMAKE_CURRENT_LIST_DIR}/texel_cache_ownership.svh"
    )
    set(bank_model
        "${CMAKE_CURRENT_LIST_DIR}/../texel_colormap_cache/texel_colormap_bank_abstract.sv"
    )
    set(checks
        "hierarchy -check -top texel_pipeline
select -assert-count 2 t:texel_colormap_bank
prep -top texel_pipeline -flatten
opt_clean -purge
async2sync
chformal -lower
memory_map
opt -full
sat -verify -set-assumes -prove-asserts -seq 2 -tempinduct -maxsteps 12 -timeout 240"
    )
    # The unit test and the indexed Doom runner use different SRAM sizes.
    get_property(ram_base GLOBAL PROPERTY "DOOM_CPU_SOC.rd32imd-tp-index-bench.WINDOW.SRAM0.BASE")
    get_property(ram_size GLOBAL PROPERTY "DOOM_CPU_SOC.rd32imd-tp-index-bench.WINDOW.SRAM0.SIZE")
    math(EXPR ram_mask "0xffffffff ^ (${ram_size} - 1)")
    file(
        CONFIGURE
        OUTPUT "${proof_dir}/run.ys"
        CONTENT
            "read_verilog -formal -sv -DTEXEL_PIPELINE_FORMAL -Itests/rtl/texel_pipeline @options@ \"@sources@\"
read_verilog -formal -sv -overwrite \"@bank_model@\"
design -save unit
@checks@
design -load unit
chparam -set COMBINE_SPANS 0 texel_pipeline
@checks@
design -load unit
chparam -set SRAM_BASE @ram_base@ -set SRAM_MASK @ram_mask@ texel_pipeline
@checks@
"
        @ONLY
    )
    doom_cpu_add_yosys_proof(
        texel-pipeline-proof
        texel_pipeline.proof
        "${proof_dir}/run.ys"
        DEPENDS ${pipeline_SOURCES} ${pipeline_HEADERS} ${properties} "${bank_model}"
        COMMENT "Proving texel command ordering and data retention"
    )
    if(BUILD_TESTING)
        set_tests_properties(
            texel_pipeline.proof
            PROPERTIES FIXTURES_SETUP texel_pipeline_proven_coverage
        )
    endif()
endblock()
