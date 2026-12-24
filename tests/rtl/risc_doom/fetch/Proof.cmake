include("${CMAKE_CURRENT_LIST_DIR}/../../../../cmake/flows/Proof.cmake")

function(doom_cpu_add_fetch_proof target config)
    doom_cpu_resolve_design(risc_doom_fetch "${config}" fetch)
    set(proof_dir "${PROJECT_BINARY_DIR}/targets/${target}")
    string(JOIN "\" \"" sources ${fetch_SOURCES})
    set(configure_fetch "")
    foreach(parameter IN LISTS fetch_PARAMETERS)
        string(REPLACE "=" " " assignment "${parameter}")
        string(
            APPEND configure_fetch
            "chparam -set ${assignment} risc_doom_fetch
"
        )
    endforeach()
    file(
        CONFIGURE
        OUTPUT "${proof_dir}/run.ys"
        CONTENT
            "read_verilog -formal -sv -DRISC_DOOM_FETCH_FORMAL -Itests/rtl/risc_doom/fetch \"@sources@\"
@configure_fetch@prep -top risc_doom_fetch
async2sync
chformal -lower
memory_map
opt_clean
sat -verify -set-assumes -prove-asserts -seq 2 -tempinduct -maxsteps 10 -timeout 45
"
        @ONLY
    )
    doom_cpu_add_yosys_proof(
        "${target}"
        "risc_doom.fetch.${config}.proof"
        "${proof_dir}/run.ys"
        DEPENDS
            ${fetch_SOURCES}
            ${fetch_HEADERS}
            "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/fetch_properties.svh"
        COMMENT "Proving fetch ordering and redirect handling"
    )
endfunction()

doom_cpu_add_fetch_proof(risc-doom-fetch-proof default)
foreach(depth IN LISTS RISC_DOOM_EXTENDED_FETCH_DEPTHS)
    doom_cpu_add_fetch_proof(risc-doom-fetch-depth-${depth}-proof depth-${depth})
endforeach()
foreach(depth IN ITEMS 2 5)
    doom_cpu_add_fetch_proof(risc-doom-fetch-btb-depth-${depth}-proof btb-depth-${depth})
endforeach()
doom_cpu_add_fetch_proof(risc-doom-fetch-redirect-next-cycle-proof redirect-next-cycle)
doom_cpu_add_fetch_proof(risc-doom-fetch-serial-proof serial)
doom_cpu_add_fetch_proof(risc-doom-fetch-serial-next-cycle-proof serial-next-cycle)
