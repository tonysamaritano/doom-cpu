include("${CMAKE_CURRENT_LIST_DIR}/../../../../cmake/flows/Proof.cmake")

# Use the same core configuration as simulation. The proofs run on demand.
function(doom_cpu_add_core_proof target config)
    doom_cpu_resolve_design(risc_doom_core "${config}" core)
    set(proof_dir "${PROJECT_BINARY_DIR}/targets/${target}")
    set(sources "")
    foreach(source IN LISTS core_SOURCES)
        string(APPEND sources " \"${source}\"")
    endforeach()
    set(options "")
    set(lsu_parameters "")
    set(cut_array_results "")
    set(cut_prediction "")
    set(connect_divider_valid "")
    set(connect_iterative_idle "")
    if(
        (RISC_DOOM_ENABLE_MULDIV IN_LIST core_DEFINES OR RISC_DOOM_ENABLE_DFIX IN_LIST core_DEFINES)
        AND NOT (
            RISC_DOOM_UARCH_MULTIPLIER=2 IN_LIST core_DEFINES
            AND RISC_DOOM_UARCH_DIVIDER=1 IN_LIST core_DEFINES
        )
    )
        set(connect_iterative_idle
            "connect -nomap -nounset -set f_iterative_idle with_muldiv.muldiv.iterative.idle"
        )
    endif()
    if(
        RISC_DOOM_UARCH_MULTIPLIER=2 IN_LIST core_DEFINES
        AND (RISC_DOOM_ENABLE_MULDIV IN_LIST core_DEFINES OR RISC_DOOM_ENABLE_DFIX IN_LIST core_DEFINES)
    )
        string(APPEND cut_array_results "cutpoint risc_doom_core/w:with_muldiv.array_product\n")
    endif()
    if(
        RISC_DOOM_UARCH_DIVIDER=1 IN_LIST core_DEFINES
        AND (RISC_DOOM_ENABLE_MULDIV IN_LIST core_DEFINES OR RISC_DOOM_ENABLE_DFIX IN_LIST core_DEFINES)
    )
        # Prove ordering and validity across the divide lane with arbitrary
        # quotient data. The arithmetic itself is checked in simulation.
        string(
            APPEND cut_array_results
            "cutpoint risc_doom_core/w:with_muldiv.array_quotient risc_doom_core/w:with_muldiv.muldiv.array_divide.computed_result\n"
        )
        set(connect_divider_valid
            "connect -nomap -nounset -set check_divide_stages.f_unit_valid with_muldiv.muldiv.array_divide.output_register.valid"
        )
        foreach(slot RANGE 18)
            string(
                APPEND connect_divider_valid
                "\nconnect -nomap -nounset -set check_divide_stages.f_operation[${slot}] divide_conveyor.operation[${slot}]"
            )
        endforeach()
    endif()
    foreach(define IN LISTS core_DEFINES)
        string(APPEND options " -D${define}")
        if(define MATCHES "^RISC_DOOM_UARCH_DATA_OUTSTANDING=([0-9]+)$")
            set(data_outstanding "${CMAKE_MATCH_1}")
        elseif(define MATCHES "^RISC_DOOM_UARCH_BRANCH_TARGET_BUFFER=[1-9][0-9]*$")
            set(cut_prediction
                "cutpoint risc_doom_core/w:d_hit risc_doom_core/w:d_taken risc_doom_core/w:d_next"
            )
        elseif(define MATCHES "^RISC_DOOM_UARCH_(LOAD_BYPASS|LSU_OFFER)=([0-9]+)$")
            string(APPEND lsu_parameters " -set ${CMAKE_MATCH_1} ${CMAKE_MATCH_2}")
        endif()
    endforeach()
    foreach(dir IN LISTS core_INCLUDE_DIRS)
        # Yosys keeps quotes in -I values. Resolve from the proof's working
        # directory so spaces in the checkout path never enter the argument.
        file(RELATIVE_PATH include_dir "${PROJECT_SOURCE_DIR}" "${dir}")
        string(APPEND options " -I${include_dir}")
    endforeach()
    set(formal_inputs
        "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/commit_properties.svh"
        "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/controller_properties.svh"
        "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/../lsu/lsu_properties.svh"
        "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/../lsu/prove.ys"
    )
    set(prove_decode "")
    set(decode_proofs "")
    if(RISC_DOOM_ENABLE_MULDIV IN_LIST core_DEFINES)
        list(APPEND decode_proofs m)
    endif()
    if(
        RISC_DOOM_ENABLE_DFIX IN_LIST core_DEFINES
        OR RISC_DOOM_ENABLE_DSPOT IN_LIST core_DEFINES
        OR RISC_DOOM_ENABLE_DLBUX IN_LIST core_DEFINES
    )
        list(APPEND decode_proofs d)
    endif()
    foreach(family IN LISTS decode_proofs)
        list(
            APPEND formal_inputs
            "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/${family}_decode_properties.v"
            "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/prove_${family}_decode.ys"
        )
        string(APPEND prove_decode "design -push-copy\n")
        if(family STREQUAL "d" AND NOT RISC_DOOM_ENABLE_MULDIV IN_LIST core_DEFINES)
            # The D properties use the M decoder as a reference even if the core omits M.
            get_property(
                reference_sources
                GLOBAL
                PROPERTY DOOM_CPU_RTL_BLOCK.risc_doom_muldiv_decode.SOURCES
            )
            foreach(source IN LISTS reference_sources)
                if(NOT source IN_LIST core_SOURCES)
                    list(APPEND formal_inputs "${source}")
                    string(
                        APPEND prove_decode
                        "read_verilog -formal -sv ${options} \"${source}\"\n"
                    )
                endif()
            endforeach()
        endif()
        string(
            APPEND prove_decode
            "read_verilog -formal -sv ${options} tests/rtl/risc_doom/core/${family}_decode_properties.v\nscript tests/rtl/risc_doom/core/prove_${family}_decode.ys\ndesign -pop\n"
        )
    endforeach()

    set(core_parameters "")
    foreach(parameter IN LISTS core_PARAMETERS)
        string(REPLACE "=" " " assignment "${parameter}")
        string(APPEND core_parameters " -set ${assignment}")
    endforeach()
    set(configure_core "")
    if(core_parameters)
        set(configure_core "chparam${core_parameters} risc_doom_core\n")
    endif()

    set(prove_lsu "")
    set(lsu_depths "${data_outstanding}")
    # Keep exercising modulo slot indexing at a non-power-of-two depth.
    if(
        NOT RISC_DOOM_ENABLE_MULDIV IN_LIST core_DEFINES
        AND NOT RISC_DOOM_ENABLE_DFIX IN_LIST core_DEFINES
    )
        list(APPEND lsu_depths 3)
    endif()
    foreach(depth IN LISTS lsu_depths)
        string(
            APPEND prove_lsu
            "design -push-copy\nread_verilog -overwrite -formal -sv -DRISC_DOOM_LSU_FORMAL -Itests/rtl/risc_doom/lsu ${options} rtl/cores/risc_doom/risc_doom_lsu.v\nchparam -set OUTSTANDING ${depth}${lsu_parameters} risc_doom_lsu\nscript tests/rtl/risc_doom/lsu/prove.ys\ndesign -pop\n"
        )
    endforeach()

    set(connect_lsu_addresses "")
    math(EXPR last_slot "${data_outstanding} - 1")
    foreach(slot RANGE ${last_slot})
        string(
            APPEND connect_lsu_addresses
            "connect -nomap -nounset -set f_lsu_address[${slot}] memory.addresses[${slot}]\n"
        )
    endforeach()
    set(controller_template "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/prove.ys.in")
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${controller_template}")
    file(READ "${controller_template}" controller_template_contents)
    string(CONFIGURE "${controller_template_contents}" prove_controller @ONLY)
    file(
        CONFIGURE
        OUTPUT "${proof_dir}/run.ys"
        CONTENT
            "read_verilog -formal -sv -DRISC_DOOM_CORE_FORMAL -Itests/rtl/risc_doom/core @options@ @sources@
@configure_core@@prove_decode@@prove_lsu@@prove_controller@"
        @ONLY
    )
    doom_cpu_add_yosys_proof(
        "${target}"
        "risc_doom.core.${config}.proof"
        "${proof_dir}/run.ys"
        DEPENDS "${controller_template}" ${core_SOURCES} ${core_HEADERS} ${formal_inputs}
        COMMENT "Proving in-order pipeline control and trap invariants"
    )
endfunction()
