include("${CMAKE_CURRENT_LIST_DIR}/../../../cmake/flows/Proof.cmake")

block()
    set(dir "${PROJECT_BINARY_DIR}/targets/local-adapter-proof")
    set(properties "${CMAKE_CURRENT_LIST_DIR}/adapter_properties.svh")
    get_property(soc GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.risc_doom_soc.SOURCES)
    get_property(core GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.risc_doom_core.SOURCES)
    list(FILTER core INCLUDE REGEX "/risc_doom_core[.]v$")
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${soc}")
    file(READ "${soc}" rtl)
    string(REGEX REPLACE "\nendmodule[ \t\r\n]*$" "" body "${rtl}")
    if(body STREQUAL rtl OR body MATCHES "endmodule")
        message(FATAL_ERROR "Expected a single risc_doom_soc module ending in endmodule")
    endif()
    file(
        CONFIGURE
        OUTPUT "${dir}/soc.sv"
        CONTENT
            "@body@
`include \"@properties@\"
endmodule
"
        @ONLY
    )

    # The core is outside the proof. Collapse only profiles with identical
    # adapter parameters, including the enables, windows and device timing.
    get_property(profiles GLOBAL PROPERTY DOOM_CPU_SOC_PROFILES)
    set(layouts "")
    set(checks "")
    set(dependencies "")
    foreach(profile IN LISTS profiles)
        get_property(design GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.DESIGN")
        if(NOT design STREQUAL "risc_doom_soc")
            continue()
        endif()
        get_property(config GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.CONFIG")
        doom_cpu_resolve_design(risc_doom_soc "${config}" model)
        list(FILTER model_PARAMETERS EXCLUDE REGEX "^CORE_")
        list(SORT model_PARAMETERS)
        list(TRANSFORM model_PARAMETERS REPLACE "=" " ")
        list(JOIN model_PARAMETERS " -set " params)
        if(params IN_LIST layouts)
            continue()
        endif()
        list(APPEND layouts "${params}")
        list(APPEND dependencies ${model_SOURCES} ${model_HEADERS})
        list(REMOVE_ITEM model_SOURCES "${soc}" "${core}")
        string(JOIN "\" \"" inputs ${model_SOURCES})
        list(TRANSFORM model_INCLUDE_DIRS PREPEND "-I")
        list(TRANSFORM model_DEFINES PREPEND "-D")
        string(JOIN " " flags ${model_INCLUDE_DIRS} ${model_DEFINES})
        set(locked "1'b0")
        set(held "1'b0")
        if("ENABLE_DMA0 1" IN_LIST model_PARAMETERS)
            set(locked with_dma0.io_arbiter.locked)
            set(held with_dma0.io_arbiter.held_dma)
        endif()

        # Reset establishes the invariant from arbitrary state. The second
        # query proves preservation across any legal step, including reset.
        string(
            APPEND checks
            "design -reset
log Proving local data adapter for ${profile}
read_verilog -sv -lib ${flags} \"${core}\"
read_verilog -formal -sv ${flags} \"${inputs}\" \"${dir}/soc.sv\"
chparam -set ${params} risc_doom_soc
hierarchy -check -top risc_doom_soc
proc
flatten
select -assert-count 1 c:processor.core
expose -evert c:processor.core
cd risc_doom_soc
connect -nomap -nounset -set f_locked ${locked}
connect -nomap -nounset -set f_held_dma ${held}
connect -nomap -nounset -set f_ready processor.core.dmem_req_ready
connect -nomap -nounset -set f_returned processor.core.dmem_rsp_valid
connect -nomap -nounset -set f_fault processor.core.dmem_rsp_fault
connect -nomap -nounset -set f_can_fault processor.core.dmem_req_can_fault
cd ..
opt_clean
memory_collect
cutpoint t:\$mem_v2
opt
check -assert
sat -verify -seq 1 -set reset 1 -prove f_bad 0
sat -verify -seq 2 -set f_legal 1 -set-at 1 f_bad 0 -prove-skip 1 -prove f_bad 0
"
        )
    endforeach()
    if(NOT layouts)
        message(FATAL_ERROR "No local adapter configurations to prove")
    endif()
    list(REMOVE_DUPLICATES dependencies)
    file(CONFIGURE OUTPUT "${dir}/run.ys" CONTENT "@checks@" @ONLY)
    doom_cpu_add_yosys_proof(
        local-adapter-proof
        local_adapter.proof
        "${dir}/run.ys"
        DEPENDS "${dir}/soc.sv" "${properties}" ${dependencies}
        COMMENT "Proving local data response ordering and fault classification"
    )
endblock()
