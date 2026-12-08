function(doom_cpu_add_muldiv_count_proof target config)
    doom_cpu_resolve_design(risc_doom_muldiv "${config}" muldiv)
    ExternalProject_Get_Property(yosys INSTALL_DIR)
    set(directory "${PROJECT_BINARY_DIR}/targets/${target}")
    string(JOIN "\" \"" sources ${muldiv_SOURCES})
    set(configure_muldiv "")
    foreach(parameter IN LISTS muldiv_PARAMETERS)
        string(REPLACE "=" " " assignment "${parameter}")
        string(APPEND configure_muldiv "chparam -set ${assignment} risc_doom_muldiv\n")
    endforeach()
    if("ENABLE_DFIX=1" IN_LIST muldiv_PARAMETERS)
        set(request_count "-prove request_cycles[1] 0 -prove request_cycles[4] 0")
    else()
        set(request_count "-prove request_cycles 33")
    endif()
    file(CONFIGURE OUTPUT "${directory}/run.ys" CONTENT
        "read_verilog -Irtl/cores/risc_doom \"@sources@\"
@configure_muldiv@prep -top risc_doom_muldiv
# radix2_iteration_count
sat -verify -seq 1 -set-def-inputs -prove iteration_cycles 33
# radix2_request_count
sat -verify -seq 1 -set-def-inputs @request_count@
" @ONLY)
    add_custom_target("${target}"
        COMMAND "${INSTALL_DIR}/bin/yosys" -Q -T -q -l "${directory}/proof.log" "${directory}/run.ys"
        WORKING_DIRECTORY "${PROJECT_SOURCE_DIR}"
        DEPENDS yosys ${muldiv_SOURCES} ${muldiv_HEADERS}
        COMMENT "Proving radix-2 multiply and division counter constants"
        VERBATIM)
endfunction()

doom_cpu_add_muldiv_count_proof(risc-doom-muldiv-radix2-proof radix2)
doom_cpu_add_muldiv_count_proof(risc-doom-muldiv-radix2-dfix-proof radix2-dfix)
