block()
    doom_cpu_resolve_design(texel_pipeline_v1 default pipeline)
    set(proof_dir "${PROJECT_BINARY_DIR}/targets/texel-pipeline-v1-proof")
    set(properties
        "${CMAKE_CURRENT_LIST_DIR}/texel_pipeline_v1_properties.svh"
        "${CMAKE_CURRENT_LIST_DIR}/texel_setup_properties.svh"
        "${CMAKE_CURRENT_LIST_DIR}/../texel_pipeline/texel_pipeline_properties.svh"
        "${CMAKE_CURRENT_LIST_DIR}/../texel_pipeline/texel_cache_ownership.svh"
    )
    set(setup_model "${CMAKE_CURRENT_LIST_DIR}/texel_setup_abstract.sv")
    set(pixel_model "${CMAKE_CURRENT_LIST_DIR}/texel_pixel_abstract.sv")
    set(bank_model
        "${CMAKE_CURRENT_LIST_DIR}/../texel_colormap_cache/texel_colormap_bank_abstract.sv"
    )
    set(options "-Itests/rtl/texel_pipeline -Itests/rtl/texel_pipeline_v1")
    foreach(directory IN LISTS pipeline_INCLUDE_DIRS)
        file(RELATIVE_PATH include_dir "${PROJECT_SOURCE_DIR}" "${directory}")
        string(APPEND options " -I${include_dir}")
    endforeach()
    string(JOIN "\" \"" sources ${pipeline_SOURCES})
    # Each endpoint proves the obligations encoded in its structural
    # contract model. The wrapper proof then composes both endpoints.
    set(lower
        "async2sync
chformal -lower
memory_map
opt -full"
    )
    set(prove
        "sat -verify -set-assumes -prove-asserts -seq 2 -tempinduct -maxsteps 12 -timeout 180"
    )
    set(checks "")
    foreach(profile IN ITEMS standalone indexed-doom arty)
        if(profile STREQUAL "standalone")
            math(EXPR ram_base "0x10000000")
            math(EXPR ram_size "512 * 1024")
        else()
            if(profile STREQUAL "arty")
                set(window DOOM_CPU_SOC.arty-game.WINDOW.GRAPHICS)
            else()
                set(window DOOM_CPU_SOC.rd32imd-tp1-index-bench.WINDOW.SRAM0)
            endif()
            get_property(ram_base GLOBAL PROPERTY "${window}.BASE")
            get_property(ram_size GLOBAL PROPERTY "${window}.SIZE")
        endif()
        math(EXPR ram_mask "0xffffffff ^ (${ram_size} - 1)")
        string(
            APPEND checks
            "log Proving ${profile} TP1 pixel endpoint
design -load tp1
chparam -set DIRECT_COMMANDS 1 -set SRAM_BASE ${ram_base} -set SRAM_MASK ${ram_mask} texel_pipeline
prep -top texel_pipeline -flatten
${lower}
${prove}
log Proving ${profile} TP1 setup endpoint
design -load tp1
chparam -set SRAM_BASE ${ram_base} -set SRAM_MASK ${ram_mask} texel_setup
prep -top texel_setup -flatten
${lower}
${prove}
log Proving ${profile} TP1 wrapper
design -load tp1
read_verilog -formal -sv -overwrite \"${pixel_model}\" \"${setup_model}\"
chparam -set SRAM_BASE ${ram_base} -set SRAM_MASK ${ram_mask} texel_pipeline_v1
prep -top texel_pipeline_v1 -flatten
${lower}
${prove}
"
        )
    endforeach()
    file(
        CONFIGURE
        OUTPUT "${proof_dir}/run.ys"
        CONTENT
            "read_verilog -formal -sv -DTEXEL_PIPELINE_FORMAL -DTEXEL_PIPELINE_V1_FORMAL -DTEXEL_SETUP_ENDPOINT_FORMAL @options@ \"@sources@\"
read_verilog -formal -sv -overwrite \"@bank_model@\"
design -save tp1
@checks@"
        @ONLY
    )
    doom_cpu_add_yosys_proof(
        texel-pipeline-v1-proof
        texel_pipeline_v1.proof
        "${proof_dir}/run.ys"
        DEPENDS
            ${pipeline_SOURCES}
            ${pipeline_HEADERS}
            ${properties}
            "${bank_model}"
            "${pixel_model}"
            "${setup_model}"
        COMMENT "Proving TP1 queue and shared SRAM safety"
    )
    set_tests_properties(
        texel_pipeline_v1.proof
        PROPERTIES FIXTURES_SETUP texel_pipeline_v1_proven_coverage
    )
endblock()
