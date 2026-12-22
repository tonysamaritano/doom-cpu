include("${CMAKE_CURRENT_LIST_DIR}/../../../../cmake/flows/Proof.cmake")

function(doom_cpu_add_muldiv_count_proof target config)
    doom_cpu_resolve_design(risc_doom_muldiv "${config}" muldiv)
    set(directory "${PROJECT_BINARY_DIR}/targets/${target}")
    string(JOIN "\" \"" sources ${muldiv_SOURCES})
    set(configure_muldiv "")
    foreach(parameter IN LISTS muldiv_PARAMETERS)
        string(REPLACE "=" " " assignment "${parameter}")
        string(APPEND configure_muldiv "chparam -set ${assignment} risc_doom_muldiv\n")
    endforeach()
    if("ENABLE_DFIX=1" IN_LIST muldiv_PARAMETERS)
        set(request_count
            "-prove iterative.request_cycles[1] 0 -prove iterative.request_cycles[4] 0"
        )
    else()
        set(request_count "-prove iterative.request_cycles 33")
    endif()
    file(
        CONFIGURE
        OUTPUT "${directory}/run.ys"
        CONTENT
            "read_verilog -Irtl/cores/risc_doom \"@sources@\"
@configure_muldiv@prep -top risc_doom_muldiv
# radix2_iteration_count
sat -verify -seq 1 -set-def-inputs -prove iterative.iteration_cycles 33
# radix2_request_count
sat -verify -seq 1 -set-def-inputs @request_count@
"
        @ONLY
    )
    doom_cpu_add_yosys_proof(
        "${target}"
        "risc_doom.muldiv.${config}.proof"
        "${directory}/run.ys"
        DEPENDS ${muldiv_SOURCES} ${muldiv_HEADERS}
        COMMENT "Proving radix-2 multiply and division counter constants"
    )
endfunction()

doom_cpu_add_muldiv_count_proof(risc-doom-muldiv-radix2-proof radix2)
doom_cpu_add_muldiv_count_proof(risc-doom-muldiv-radix2-dfix-proof radix2-dfix)
