include("${CMAKE_CURRENT_LIST_DIR}/../../../cmake/flows/Proof.cmake")

block()
    set(dir "${PROJECT_BINARY_DIR}/targets/arty-decode-proof")
    set(properties "${CMAKE_CURRENT_LIST_DIR}/decode_properties.svh")
    get_property(soc GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.cached_soc.SOURCES)
    list(FILTER soc INCLUDE REGEX "/cached_soc[.]v$")
    set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${soc}")
    file(READ "${soc}" rtl)
    string(REGEX REPLACE "\nendmodule[ \t\r\n]*$" "" body "${rtl}")
    if(body STREQUAL rtl OR body MATCHES "endmodule")
        message(FATAL_ERROR "Expected a single cached_soc module ending in endmodule")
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
    # arbitrary replies. Keep the console peripherals and inspect their ports.
    get_property(system GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.risc_doom_system.SOURCES)
    get_property(sram GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.sram.SOURCES)
    set(checks "")
    set(inputs "")
    foreach(
        config
        IN
        ITEMS
            game
            lcd
            console
            console-lcd
            console-shallow-lcd
            console-flash-lcd
            console-net
            console-flash-net
            console-stream
            console-flash-stream
            console-power
            console-storage
    )
        doom_cpu_resolve_design(cached_soc ${config} model)
        set(cells ${model_SOURCES})
        list(
            FILTER cells
            INCLUDE
            REGEX
                "/(risc_doom_core|line_cache|uart|cached_graphics|perf_counters|flash_reader|mii_mac|power_meter|sd_spi|cached_boot_rom)[.]v$"
        )
        set(devices ${model_SOURCES})
        list(FILTER devices INCLUDE REGEX "/(irq_timer|input_levels)[.]v$")
        set(device_ports "")
        set(console 0)
        if(config MATCHES "^console")
            set(console 1)
            set(device_ports
                "connect -nounset -set f_sources with_console.interrupts.sources
connect -nounset -set f_due with_console.interrupts.due
connect -nounset -set f_enabled with_console.interrupts.enabled
connect -nounset -set f_rx console.rx_irq
connect -nounset -set f_tx console.tx_irq
connect -nounset -set f_error console.rx_error
connect -nounset -set f_timer_data with_console.interrupts.req_data
connect -nounset -set f_timer_word with_console.interrupts.req_word
connect -nounset -set f_timer_mask with_console.interrupts.req_mask
connect -nounset -set f_timer_write with_console.interrupts.req_write
connect -nounset -set f_inputs_valid with_inputs.controls.req_valid
connect -nounset -set f_inputs_write with_inputs.controls.req_write
connect -nounset -set f_inputs_mask with_inputs.controls.req_mask
connect -nounset -set f_inputs_meta with_inputs.controls.meta
connect -nounset -set f_inputs_levels with_inputs.controls.levels"
            )
        endif()
        set(flash 0)
        set(net 0)
        set(extra "")
        if(config MATCHES "^console-(flash-|power|storage)")
            set(flash 1)
            set(extra " c:with_flash.reader")
            string(
                APPEND device_ports
                "
connect -nounset -set f_flash_valid with_flash.reader.req_valid
connect -nounset -set f_flash_word with_flash.reader.req_word"
            )
        endif()
        if(config MATCHES "-(net|stream|power|storage)$")
            set(net 1)
            string(APPEND extra " c:with_net.mac")
            string(
                APPEND device_ports
                "
connect -nounset -set f_net_valid with_net.mac.req_valid
connect -nounset -set f_net_word with_net.mac.req_word
connect -nounset -set f_net_write with_net.mac.req_write
connect -nounset -set f_net_mask with_net.mac.req_mask
connect -nounset -set f_net_data with_net.mac.req_data"
            )
        endif()
        if(config MATCHES "-(power|storage)$")
            string(APPEND extra " c:meter_device")
            string(
                APPEND device_ports
                "
connect -nounset -set f_meter_valid meter_device.read
connect -nounset -set f_meter_word meter_device.word"
            )
        endif()
        if(config STREQUAL "console-storage")
            string(APPEND extra " c:with_sd.socket")
            string(
                APPEND device_ports
                "
connect -nounset -set f_sd_valid with_sd.socket.req_valid
connect -nounset -set f_sd_write with_sd.socket.req_write
connect -nounset -set f_sd_word with_sd.socket.req_word
connect -nounset -set f_sd_data with_sd.socket.req_data
connect -nounset -set f_sd_mask with_sd.socket.req_mask"
            )
        endif()
        if(config MATCHES "-(stream|power|storage)$")
            string(APPEND device_ports "\nconnect -nounset -set f_mac_irq with_net.mac.rx_irq")
        endif()
        list(APPEND inputs ${cells} ${model_HEADERS} ${devices})
        list(TRANSFORM model_INCLUDE_DIRS PREPEND "-I")
        list(TRANSFORM model_DEFINES PREPEND "-D")
        string(JOIN " " flags ${model_INCLUDE_DIRS} ${model_DEFINES})
        string(JOIN "\" \"" endpoints ${cells})
        string(JOIN "\" \"" modules "${system}" "${sram}" ${devices} "${dir}/soc.sv")
        # Compare the elaborated instance, before eversion, with its aperture.
        get_property(bytes GLOBAL PROPERTY "DOOM_CPU_SOC.arty-${config}.WINDOW.SRAM0.SIZE")
        math(EXPR words "${bytes} / 4")
        list(TRANSFORM model_PARAMETERS REPLACE "=" " ")
        list(JOIN model_PARAMETERS " -set " params)
        set(lcd 0)
        if(config MATCHES "(lcd|stream|power|storage)$")
            set(lcd 1)
        endif()
        string(
            APPEND checks
            "design -reset
read_verilog -sv -lib ${flags} \"${endpoints}\"
read_verilog -formal -sv ${flags} \"${modules}\"
chparam -set ${params} cached_soc
hierarchy -check -top cached_soc
proc
memory_collect *sram*
select -assert-count 4 *sram*/r:SIZE=${words} *sram*/r:WIDTH=8 %i
blackbox *sram*
flatten
select -assert-count 1 c:processor.core
expose -evert c:processor.core c:cache c:video c:scratchpad c:console c:perf c:boot_rom${extra}
cd cached_soc
connect -nounset -set f_lcd 1'b${lcd}
connect -nounset -set f_flash 1'b${flash}
connect -nounset -set f_net 1'b${net}
connect -nounset -set f_console 1'b${console}
${device_ports}
connect -nounset -set f_irq processor.core.irq_external
connect -nounset -set f_can_fault processor.core.dmem_req_can_fault
connect -nounset -set f_fetch cache.i_valid
connect -nounset -set f_boot boot_rom.read
connect -nounset -set f_word boot_rom.address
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
    file(CONFIGURE OUTPUT "${dir}/run.ys" CONTENT "@checks@" @ONLY)
    doom_cpu_add_yosys_proof(
        arty-decode-proof
        arty_decode.proof
        "${dir}/run.ys"
        DEPENDS "${soc}" "${dir}/soc.sv" "${properties}" "${system}" "${sram}" ${inputs}
        COMMENT "Proving Arty fetch, data routing and fault classification"
    )
endblock()
