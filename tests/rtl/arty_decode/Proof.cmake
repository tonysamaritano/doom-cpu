include("${CMAKE_CURRENT_LIST_DIR}/../../../cmake/flows/Proof.cmake")

block()
    set(dir "${PROJECT_BINARY_DIR}/targets/arty-decode-proof")
    set(properties "${CMAKE_CURRENT_LIST_DIR}/decode_properties.svh")
    get_property(soc GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.arty_e1m1_soc.SOURCES)
    list(FILTER soc INCLUDE REGEX "/arty_e1m1_soc[.]v$")
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${soc}")
    file(READ "${soc}" rtl)
    # The boot word is arbitrary. Keep the real read arbitration and reply mux.
    string(REGEX REPLACE "initial[ \n\r\t]+[$]readmemh[(][^;]*;" "" rtl "${rtl}")
    string(REGEX REPLACE "\nendmodule[ \t\r\n]*$" "" body "${rtl}")
    if(body STREQUAL rtl OR body MATCHES "endmodule")
        message(FATAL_ERROR "Expected a single arty_e1m1_soc module ending in endmodule")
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

    # Resolve the normal include paths and defines, including cached_windows.vh.
    # Check the real scratch arrays before replacing the endpoint with
    # arbitrary replies. Other endpoints only need their port declarations.
    doom_cpu_resolve_design(arty_e1m1_soc game model)
    get_property(system GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.risc_doom_system.SOURCES)
    get_property(sram GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.sram.SOURCES)
    set(cells ${model_SOURCES})
    list(
        FILTER cells
        INCLUDE
        REGEX "/(risc_doom_core|arty_cache|uart|arty_graphics|arty_perf)[.]v$"
    )
    list(TRANSFORM model_INCLUDE_DIRS PREPEND "-I")
    list(TRANSFORM model_DEFINES PREPEND "-D")
    string(JOIN " " flags ${model_INCLUDE_DIRS} ${model_DEFINES})
    string(JOIN "\" \"" inputs ${cells})
    set(checks "")
    foreach(config IN ITEMS game lcd)
        # Compare the elaborated instance, before eversion, with its aperture.
        get_property(bytes GLOBAL PROPERTY "DOOM_CPU_SOC.arty-${config}.WINDOW.SRAM0.SIZE")
        math(EXPR words "${bytes} / 4")
        get_property(
            parameters
            GLOBAL
            PROPERTY "DOOM_CPU_DESIGN.arty_e1m1_soc.CONFIG.${config}.PARAMETERS"
        )
        list(TRANSFORM parameters REPLACE "=" " ")
        list(JOIN parameters " -set " params)
        set(lcd 0)
        if(config STREQUAL "lcd")
            set(lcd 1)
        endif()
        string(
            APPEND checks
            "design -load source
chparam -set ${params} arty_e1m1_soc
hierarchy -check -top arty_e1m1_soc
proc
memory_collect *sram*
select -assert-count 4 *sram*/r:SIZE=${words} *sram*/r:WIDTH=8 %i
blackbox *sram*
flatten
select -assert-count 1 c:processor.core
expose -evert c:processor.core c:cache c:video c:scratchpad c:console c:perf
cutpoint w:boot_word
cd arty_e1m1_soc
connect -nounset -set f_lcd 1'b${lcd}
connect -nounset -set f_can_fault processor.core.dmem_req_can_fault
connect -nounset -set f_fetch cache.i_valid
connect -nounset -set f_ddr cache.d_valid
connect -nounset -set f_sram scratchpad.req_valid
connect -nounset -set f_scratch_word scratchpad.word_address
connect -nounset -set f_uart console.req_valid
connect -nounset -set f_perf perf.read
connect -nounset -set f_video video.req_valid
connect -nounset -set f_control video.req_control
connect -nounset -set f_panel video.req_lcd
connect -nounset -set f_video_write video.req_write
connect -nounset -set f_video_address video.req_addr
connect -nounset -set f_video_mask video.req_mask
connect -nounset -set f_video_data video.req_data
cd ..
opt_clean
async2sync
chformal -lower
opt
check -assert
select -assert-any t:\$assert
sat -verify -prove-asserts -seq 3 -tempinduct -maxsteps 4 -timeout 30
"
        )
    endforeach()
    file(
        CONFIGURE
        OUTPUT "${dir}/run.ys"
        CONTENT
            "read_verilog -sv -lib @flags@ \"@inputs@\"
read_verilog -formal -sv @flags@ \"@system@\" \"@sram@\" \"@dir@/soc.sv\"
design -save source
@checks@"
        @ONLY
    )
    doom_cpu_add_yosys_proof(
        arty-decode-proof
        arty_decode.proof
        "${dir}/run.ys"
        DEPENDS
            "${soc}"
            "${dir}/soc.sv"
            "${properties}"
            "${system}"
            "${sram}"
            ${cells}
            ${model_HEADERS}
        COMMENT "Proving Arty fetch, data routing and fault classification"
    )
endblock()
