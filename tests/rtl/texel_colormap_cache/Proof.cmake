block()
    set(dir "${PROJECT_BINARY_DIR}/targets/texel-colormap-bank-proof")
    set(bank "${PROJECT_SOURCE_DIR}/rtl/peripherals/texel/texel_colormap_bank.v")
    set(properties "${CMAKE_CURRENT_LIST_DIR}/texel_colormap_bank_properties.svh")
    file(
        CONFIGURE
        OUTPUT "${dir}/run.ys"
        CONTENT
            "read_verilog -formal -sv -DTEXEL_COLORMAP_BANK_FORMAL -Itests/rtl/texel_colormap_cache \"@bank@\"
prep -top texel_colormap_bank
async2sync
chformal -lower
memory_map
opt -full
sat -verify -prove-asserts -seq 2 -tempinduct -maxsteps 5 -timeout 120
"
        @ONLY
    )
    doom_cpu_add_yosys_proof(
        texel-colormap-bank-proof
        texel_colormap_bank.proof
        "${dir}/run.ys"
        DEPENDS "${bank}" "${properties}"
        COMMENT "Proving synchronous colormap bank reads, writes and output retention"
    )
endblock()
