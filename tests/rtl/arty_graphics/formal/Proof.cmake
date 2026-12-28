block()
    set(dir "${PROJECT_BINARY_DIR}/targets/arty-graphics-proof")
    set(properties "${CMAKE_CURRENT_LIST_DIR}/graphics_properties.svh")
    set(palette "${CMAKE_CURRENT_LIST_DIR}/palette_properties.svh")
    set(models "${CMAKE_CURRENT_LIST_DIR}/endpoints.sv")
    get_property(graphics GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.cached_graphics.SOURCES)
    get_property(tp1 GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.texel_pipeline_v1.SOURCES)
    get_property(arbiter GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.sram_arbiter.SOURCES)
    set(capture "")
    foreach(block IN ITEMS lcd_controller frame_capture frame_palette dual_clock_ram)
        get_property(source GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.${block}.SOURCES)
        list(APPEND capture "${source}")
    endforeach()
    list(JOIN capture "\" \"" capture_files)
    list(FILTER graphics INCLUDE REGEX "/cached_graphics[.]v$")
    list(FILTER tp1 INCLUDE REGEX "/texel_pipeline_v1_access[.]v$")
    set(registers "${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}/texel_pipeline_v1_regs.vh")
    file(RELATIVE_PATH headers "${PROJECT_SOURCE_DIR}" "${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}")

    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${graphics}")
    file(READ "${graphics}" rtl)
    string(REGEX REPLACE "\nendmodule[ \t\r\n]*$" "" body "${rtl}")
    if(body STREQUAL rtl OR body MATCHES "endmodule")
        message(FATAL_ERROR "Expected a single cached_graphics module ending in endmodule")
    endif()
    file(
        CONFIGURE
        OUTPUT "${dir}/arty_graphics.sv"
        CONTENT
            "@body@
`ifdef PALETTE_PROOF
`include \"palette_properties.svh\"
`else
`include \"graphics_properties.svh\"
`endif
endmodule
"
        @ONLY
    )

    set(checks "")
    set(read
        "read_verilog -formal -sv -Itests/rtl/arty_graphics/formal -I${headers} \"${tp1}\" \"${arbiter}\" \"${models}\" \"${dir}/arty_graphics.sv\""
    )
    foreach(mode IN ITEMS 0 1 stream)
        set(lcd ${mode})
        set(stream 0)
        set(load "design -load bridge")
        set(display "")
        if(mode STREQUAL "stream")
            set(lcd 1)
            set(stream 1)
            string(REPLACE "read_verilog " "read_verilog -DCACHED_STREAM " stream_read "${read}")
            set(load
                "design -reset
${stream_read}"
            )
            set(display
                "connect -nomap -nounset -set f_configure with_stream.video.configure
connect -nomap -nounset -set f_palette with_stream.frame.palette_write
connect -nomap -nounset -set f_present with_stream.frame.present
connect -nomap -nounset -set f_launch with_stream.launch
connect -nomap -nounset -set f_video with_stream.video.launch
connect -nomap -nounset -set f_panel with_stream.serial_panel.mirror.launch
connect -nomap -nounset -set f_panel_busy with_stream.serial_panel.mirror.busy
connect -nomap -nounset -set f_saved_mode with_stream.panel_only
connect -nomap -nounset -set f_saved_network with_stream.network_only
connect -nomap -nounset -set f_capture with_stream.frame.capture
connect -nomap -nounset -set f_busy with_stream.frame.busy
connect -nomap -nounset -set f_lcd_data with_stream.frame.data"
            )
        elseif(lcd)
            set(display
                "connect -nomap -nounset -set f_configure with_lcd.display.configure
connect -nomap -nounset -set f_palette with_lcd.display.palette_write
connect -nomap -nounset -set f_present with_lcd.display.present
connect -nomap -nounset -set f_launch with_lcd.display.launch
connect -nomap -nounset -set f_capture with_lcd.display.capture
connect -nomap -nounset -set f_busy with_lcd.display.busy
connect -nomap -nounset -set f_lcd_data with_lcd.display.data"
            )
        endif()
        string(
            APPEND checks
            "${load}
chparam -set ENABLE_LCD ${lcd} -set ENABLE_STREAM ${stream} -set CLOCK_HZ ${CACHED_CPU_HZ} cached_graphics
hierarchy -top cached_graphics
proc
flatten
cd cached_graphics
connect -nomap -nounset -set f_wr_valid commands.wr_valid
connect -nomap -nounset -set f_wr_data commands.wr_data
connect -nomap -nounset -set f_rd_ready commands.rd_ready
connect -nomap -nounset -set f_waiting commands.waiting
connect -nomap -nounset -set f_depth commands.depth
connect -nomap -nounset -set f_tag commands.tag
connect -nomap -nounset -set f_saved commands.saved
connect -nomap -nounset -set f_ram_valid ram.req_valid
connect -nomap -nounset -set f_ram_payload ram.payload
connect -nomap -nounset -set f_pushes commands.pushes
connect -nomap -nounset -set f_pops commands.pops
connect -nomap -nounset -set f_read_in commands.read_in
connect -nomap -nounset -set f_read_out commands.read_out
connect -nomap -nounset -set f_barrier commands.barrier
connect -nomap -nounset -set f_tp_valid with_tp1.tp1.mmio_req_valid
connect -nomap -nounset -set f_tp_fault with_tp1.tp1.mmio_req_can_fault
connect -nomap -nounset -set f_tp_payload with_tp1.tp1.payload
${display}
cd
opt
clk2fflogic
opt
check -assert
select -assert-any t:\$assert
sat -verify -set-assumes -prove-asserts -seq 2 -tempinduct -maxsteps 8 -timeout 300
"
        )
    endforeach()
    # Keep the arbitrary-ready endpoint checks above. Also prove the real
    # palette writer stays paired with a pending PRESENT on both paths.
    string(REPLACE "read_verilog " "read_verilog -DPALETTE_PROOF " palette_read "${read}")
    string(
        APPEND checks
        "design -reset
${palette_read}
read_verilog -formal -sv -overwrite \"${capture_files}\"
design -save palette
"
    )
    foreach(stream IN ITEMS 0 1)
        if(stream)
            set(frame with_stream.frame)
        else()
            set(frame with_lcd.display.frame)
        endif()
        string(
            APPEND checks
            "design -load palette
chparam -set ENABLE_LCD 1 -set ENABLE_STREAM ${stream} -set CLOCK_HZ ${CACHED_CPU_HZ} cached_graphics
hierarchy -top cached_graphics
proc
flatten
cd cached_graphics
connect -nomap -nounset -set copying_palette ${frame}.palette.copy
connect -nomap -nounset -set palette_address ${frame}.palette.entry
opt_clean
select palette_safe %ci*
# Establish the invariant on reset, then preserve it from any matching state.
sat -verify -seq 2 -set-at 1 reset 1 -prove-skip 1 -prove palette_safe 1 -timeout 30
sat -verify -seq 2 -set-at 1 palette_safe 1 -prove-skip 1 -prove palette_safe 1 -timeout 30
"
        )
    endforeach()
    file(
        CONFIGURE
        OUTPUT "${dir}/run.ys"
        CONTENT
            "@read@
design -save bridge
@checks@"
        @ONLY
    )
    doom_cpu_add_yosys_proof(
        arty-graphics-proof
        arty_graphics.proof
        "${dir}/run.ys"
        DEPENDS
            "${graphics}"
            "${dir}/arty_graphics.sv"
            "${properties}"
            "${palette}"
            ${capture}
            "${models}"
            "${tp1}"
            "${arbiter}"
            "${registers}"
            async-fifo-proof
        COMMENT "Proving ordered graphics requests and cross-clock completions"
    )
endblock()
