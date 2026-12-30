include("${PROJECT_SOURCE_DIR}/cmake/flows/simulation/VerilatorOptions.cmake")
block()
    ExternalProject_Get_Property(verilator INSTALL_DIR)
    set(verilator "${INSTALL_DIR}/bin/verilator")
    ExternalProject_Get_Property(yosys INSTALL_DIR)
    set(cells "${INSTALL_DIR}/share/yosys/xilinx")
    get_property(configs GLOBAL PROPERTY DOOM_CPU_DESIGN.arty_a7_game.CONFIGS)
    foreach(config IN LISTS configs)
        if(config STREQUAL "default")
            set(name arty_game)
        else()
            string(REPLACE "-" "_" name "arty_${config}")
        endif()
        set(lint "${PROJECT_BINARY_DIR}/targets/${name}-lint")
        file(MAKE_DIRECTORY "${lint}")
        doom_cpu_resolve_design(arty_a7_game ${config} board)
        list(APPEND lint_sources ${board_SOURCES})
        doom_cpu_verilator_options(board options)
        add_test(
            NAME ${name}.lint
            COMMAND
                "${verilator}" --lint-only -Wwarn-UNUSEDPARAM --timescale 1ps/1ps --top-module
                "${board_TOP}" --Mdir "${lint}" ${options}
                "${CMAKE_CURRENT_LIST_DIR}/ddr3_lint/generated.vlt"
                "${CMAKE_CURRENT_LIST_DIR}/ddr3_lint/third_party.vlt" -v "${cells}/cells_sim.v" -v
                "${cells}/cells_xtra.v" ${board_SOURCES}
            WORKING_DIRECTORY "${lint}"
        )
        set_property(TEST ${name}.lint PROPERTY LABELS arty-ci)
    endforeach()
    set(rom_dir "${PROJECT_BINARY_DIR}/targets/arty-game-rom")
    get_target_property(reset_guest arty-reset-guest DOOM_CPU_FIRMWARE_ROM)
    set(probe "${PROJECT_BINARY_DIR}/targets/arty-reset-sim/app/arty_reset_test")
    add_test(NAME arty_reset.sequence COMMAND "${probe}" "${reset_guest}")
    add_test(NAME arty_reset.control COMMAND "${probe}" "${reset_guest}" --broken)
    set_tests_properties(
        arty_reset.sequence
        arty_reset.control
        PROPERTIES WORKING_DIRECTORY "${rom_dir}" LABELS "rtl-firmware;arty-ci" TIMEOUT 240
    )
    add_dependencies(rtl-firmware-test-inputs arty-reset-sim arty-reset-guest)
    set(sim_dir "${PROJECT_BINARY_DIR}/targets")
    set(boot "${sim_dir}/arty-game-boot-sim/app/arty_game_sim")
    function(add_console_guest name steps cycles)
        get_target_property(image arty-console-${name} DOOM_CPU_FIRMWARE_ROM)
        add_test(
            NAME arty_console_functional.${name}
            COMMAND
                rd32-interpreter --profile rd32imd-console ${ARGN} --stop-on-line OK --max-steps
                ${steps} "${image}"
        )
        set_tests_properties(
            arty_console_functional.${name}
            PROPERTIES LABELS "rtl-firmware;arty-ci" TIMEOUT 15
        )
        foreach(config IN ITEMS console console-lcd)
            set(console "${sim_dir}/arty-${config}-sim/app/arty_game_sim")
            string(REPLACE "-" "_" suite "${config}")
            add_test(
                NAME arty_${suite}.${name}
                COMMAND
                    "${console}" --console "${image}" ${ARGN} --stop-on-line OK --cycles ${cycles}
                WORKING_DIRECTORY "${rom_dir}"
            )
        endforeach()
        set_tests_properties(
            arty_console.${name}
            arty_console_lcd.${name}
            PROPERTIES LABELS "rtl-firmware;arty-ci" TIMEOUT 60
        )
    endfunction()
    add_console_guest(timer 1000000 3000000)
    add_console_guest(inputs 1000000 3000000)
    add_console_guest(ddr 100000 1500000)
    get_target_property(timer_image arty-console-timer DOOM_CPU_FIRMWARE_ROM)
    get_target_property(ddr_image arty-console-ddr DOOM_CPU_FIRMWARE_ROM)
    get_target_property(frame_image arty-console-frame DOOM_CPU_FIRMWARE_ROM)
    doom_cpu_add_fpga_rom(arty-console-preload-rom arty-console-preload rd32imd-arty-boot)
    # Both profiles execute the same probe from preloaded DDR. The flash
    # model needs a backing file but the preload ROM never reads the slot.
    get_target_property(meter_image arty-console-meter DOOM_CPU_FIRMWARE_ROM)
    add_test(
        NAME arty_power_tft.guest
        COMMAND
            "${sim_dir}/arty-power-tft-sim/app/arty_game_sim" --meter-fixture --flash
            "${meter_image}" --mii-off --console "${meter_image}" --preload --stop-on-line OK
            --cycles 2000000
    )
    add_test(
        NAME arty_console.no_meter
        COMMAND
            "${sim_dir}/arty-console-sim/app/arty_game_sim" --console "${meter_image}" --preload
            --stop-on-line NA --cycles 2000000
    )
    set_tests_properties(
        arty_power_tft.guest
        arty_console.no_meter
        PROPERTIES
            WORKING_DIRECTORY "${sim_dir}/arty-console-preload-rom"
            LABELS "rtl-firmware;arty-ci"
            TIMEOUT 60
    )
    add_dependencies(rtl-firmware-test-inputs arty-console-meter arty-power-tft-sim)
    foreach(config IN ITEMS console console-lcd)
        string(REPLACE "-" "_" suite "${config}")
        add_test(
            NAME arty_${suite}.preload
            COMMAND
                "${Python3_EXECUTABLE}" -B
                "${CMAKE_CURRENT_LIST_DIR}/../firmware/check_console_preload.py"
                "${sim_dir}/arty-${config}-sim/app/arty_game_sim" "${timer_image}" "${rom_dir}"
                "${sim_dir}/arty-console-preload-rom" "${ddr_image}"
        )
        set_tests_properties(
            arty_${suite}.preload
            PROPERTIES LABELS "rtl-firmware;arty-ci" TIMEOUT 60
        )
        add_test(
            NAME arty_${suite}.frame
            COMMAND
                "${Python3_EXECUTABLE}" -B
                "${CMAKE_CURRENT_LIST_DIR}/../firmware/check_console_frame.py"
                "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
                "${sim_dir}/arty-${config}-sim/app/arty_game_sim" "${frame_image}" "${suite}"
            WORKING_DIRECTORY "${sim_dir}/arty-console-preload-rom"
        )
        set_tests_properties(
            arty_${suite}.frame
            PROPERTIES LABELS "rtl-firmware;arty-ci" TIMEOUT 60
        )
    endforeach()
    add_test(
        NAME arty_console.events
        COMMAND
            "${Python3_EXECUTABLE}" -B
            "${CMAKE_CURRENT_LIST_DIR}/../firmware/check_console_events.py"
            "${sim_dir}/arty-console-sim/app/arty_game_sim" "${timer_image}"
        WORKING_DIRECTORY "${rom_dir}"
    )
    set_tests_properties(arty_console.events PROPERTIES LABELS "rtl-firmware;arty-ci" TIMEOUT 60)
    add_console_guest(switch 2000000 6500000)
    # The pin test consumes one byte, fills the queue, then overruns it.
    math(EXPR repeats "${CACHED_CONSOLE_RX_DEPTH} / 8")
    string(REPEAT "01234567" ${repeats} payload)
    add_console_guest(uart 1000000 3000000 --exchange RX "@${payload}!#")
    string(REPEAT "a" ${CACHED_CONSOLE_RX_TRIGGER} batch)
    add_console_guest(batch 1000000 3000000 --exchange RX "${batch}b")
    foreach(engine IN ITEMS functional console console-lcd)
        if(engine STREQUAL "functional")
            set(runner "$<TARGET_FILE:rd32-interpreter>")
            set(suite "arty_console_functional")
        else()
            set(runner "${sim_dir}/arty-${engine}-sim/app/arty_game_sim")
            string(REPLACE "-" "_" suite "arty_${engine}")
        endif()
        foreach(case IN ITEMS dialog pins)
            get_target_property(image arty-console-${case} DOOM_CPU_FIRMWARE_ROM)
            add_test(
                NAME ${suite}.${case}
                COMMAND
                    "${Python3_EXECUTABLE}" -B
                    "${CMAKE_CURRENT_LIST_DIR}/../firmware/check_console_${case}.py" "${engine}"
                    "${runner}" "${image}"
                WORKING_DIRECTORY "${rom_dir}"
            )
            set_tests_properties(
                ${suite}.${case}
                PROPERTIES LABELS "rtl-firmware;arty-ci" TIMEOUT 120
            )
        endforeach()
    endforeach()
    get_target_property(load_guest arty-console-load DOOM_CPU_FIRMWARE_ROM)
    foreach(workload IN ITEMS idle shallow busy)
        set(config console-lcd)
        if(workload STREQUAL "shallow")
            set(config console-shallow-lcd)
        endif()
        add_test(
            NAME arty_console_lcd.load.${workload}
            COMMAND
                "${Python3_EXECUTABLE}" -B
                "${CMAKE_CURRENT_LIST_DIR}/../firmware/check_console_load.py"
                "${sim_dir}/arty-${config}-sim/app/arty_game_sim" "${load_guest}"
                ${CACHED_CONSOLE_RX_DEPTH} ${workload}
            WORKING_DIRECTORY "${rom_dir}"
        )
        set_tests_properties(
            arty_console_lcd.load.${workload}
            PROPERTIES LABELS "rtl-firmware;arty-ci" TIMEOUT 300
        )
    endforeach()
    add_test(
        NAME arty_flash.boot
        COMMAND
            "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/../firmware/check_flash_boot.py"
            "${sim_dir}/arty-flash-sim/app/arty_game_sim" "${timer_image}" "${ARTY_FLASH_MAGIC}"
            "${ARTY_GAME_IMAGE_SIZE}"
        WORKING_DIRECTORY "${sim_dir}/arty-flash-rom"
    )
    set_tests_properties(arty_flash.boot PROPERTIES LABELS "rtl-firmware;arty-ci" TIMEOUT 60)
    set(console_inputs
        arty-flash-rom
        arty-flash-sim
        rd32-interpreter
        arty-console-sim
        arty-console-lcd-sim
        arty-console-shallow-lcd-sim
        arty-console-preload-rom
        arty-console-ddr
        arty-console-frame
        llvm-objdump
        arty-console-timer
        arty-console-inputs
        arty-console-switch
        arty-console-uart
        arty-console-batch
        arty-console-dialog
        arty-console-pins
        arty-console-load
    )
    add_dependencies(rtl-firmware-test-inputs ${console_inputs})
    set(lcd_sim "${sim_dir}/arty-lcd-game-sim/app/arty_game_sim")
    doom_cpu_add_fpga_rom(arty-map-rom arty-map rd32imd-arty-boot)
    get_target_property(map_image arty-map DOOM_CPU_FIRMWARE_ROM)
    add_test(NAME arty_game.map COMMAND "${boot}" --map "${map_image}")
    add_test(NAME arty_lcd.map COMMAND "${lcd_sim}" --map "${map_image}")
    set_tests_properties(
        arty_game.map
        arty_lcd.map
        PROPERTIES
            WORKING_DIRECTORY "${sim_dir}/arty-map-rom"
            LABELS "rtl-firmware;arty-ci"
            TIMEOUT 30
    )
    get_target_property(smoke arty-game-smoke DOOM_CPU_FIRMWARE_ROM)
    add_test(
        NAME arty_game.boot
        COMMAND "${boot}" --boot-smoke "${smoke}" --handshake-only
        WORKING_DIRECTORY "${rom_dir}"
    )
    doom_cpu_add_fpga_rom(arty-game-data-rom arty-game-data rd32imd-arty-boot)
    add_test(
        NAME arty_game.data
        COMMAND "${boot}" --data-port
        WORKING_DIRECTORY "${sim_dir}/arty-game-data-rom"
    )
    set_tests_properties(arty_game.boot arty_game.data PROPERTIES LABELS "rtl-firmware;arty-ci")
    add_dependencies(
        rtl-firmware-test-inputs
        arty-game-boot-sim
        arty-game-smoke
        arty-game-rom
        arty-game-data-rom
        arty-map-rom
    )
    add_custom_target(
        check-arty-game
        COMMAND
            "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
            --no-tests=error -R
            "^(arty_cache[.]|arty_graphics[.]regression$|arty_game[.]|arty_a7[.]packaging$)"
        DEPENDS
            arty-game-boot-sim
            arty-game-smoke
            arty-game-rom
            arty-game-data-rom
            arty-map-rom
            arty-cache-sim
            arty-graphics-sim
            arty-game-synth
            async-fifo-proof
            risc-doom-core-${ARTY_GAME_CPU}-proof
            texel-pipeline-v1-proof
        USES_TERMINAL
        VERBATIM
    )
    get_target_property(bars arty-lcd-bars DOOM_CPU_FIRMWARE_ROM)
    add_test(
        NAME arty_lcd.bars
        COMMAND "${lcd_sim}" --lcd-bars "${bars}"
        WORKING_DIRECTORY "${rom_dir}"
    )
    set_tests_properties(arty_lcd.bars PROPERTIES LABELS "rtl-firmware;arty-ci" TIMEOUT 240)
    add_test(
        NAME arty_console_lcd.panel
        COMMAND
            "${Python3_EXECUTABLE}" -B
            "${CMAKE_CURRENT_LIST_DIR}/../firmware/check_console_panel.py"
            "${sim_dir}/arty-console-lcd-sim/app/arty_game_sim" "${bars}" ${CACHED_CPU_HZ}
        WORKING_DIRECTORY "${sim_dir}/arty-console-preload-rom"
    )
    set_tests_properties(
        arty_console_lcd.panel
        PROPERTIES LABELS "rtl-firmware;arty-ci" TIMEOUT 780
    )
    add_dependencies(rtl-firmware-test-inputs arty-lcd-bars arty-lcd-game-sim)
    # Board lint reads the prepared DDR controller and the Yosys Xilinx models.
    # Generic estimates stop below the wrapper, with no FPGA mapping or route.
    add_custom_target(
        arty-ci-inputs
        DEPENDS
            verilator
            yosys
            test-tp0-sim
            test-tp1-sim
            tp0-fault-rom
            tp1-fault-rom
            ${lint_sources}
            arty-reset-guest
            arty-reset-sim
            arty-game-boot-sim
            arty-game-smoke
            arty-game-rom
            arty-game-data-rom
            arty-map-rom
            arty-lcd-bars
            arty-lcd-game-sim
            ${console_inputs}
    )
    add_custom_target(
        check-arty-ci
        COMMAND
            "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
            --no-tests=error -L "^arty-ci$"
        DEPENDS arty-ci-inputs
        USES_TERMINAL
        VERBATIM
    )
    add_custom_target(
        check-arty-lcd
        COMMAND
            "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
            --no-tests=error -R
            "^(arty_lcd[.]|arty_graphics[.]lcd$|arty_cache[.]|arty_a7[.]packaging$|arty_demo1[.]host$|arty_game[.]host$)"
        DEPENDS
            arty-lcd-bars
            arty-lcd-game-sim
            arty-game-rom
            arty-map-rom
            arty-graphics-lcd-sim
            arty-cache-sim
            arty-lcd-synth
            async-fifo-proof
            risc-doom-core-${ARTY_GAME_CPU}-proof
            texel-pipeline-v1-proof
        USES_TERMINAL
        VERBATIM
    )
    # Full serial transfers and game startup take minutes in Verilator.
    if(TARGET arty-e1m1-game-tp1)
        get_target_property(demo arty-demo1-game-tp1 DOOM_CPU_FIRMWARE_ROM)
        get_target_property(cpu_demo arty-demo1-game DOOM_CPU_FIRMWARE_ROM)
        get_target_property(lcd_guest arty-demo1-game-lcd DOOM_CPU_FIRMWARE_ROM)
        set(demo_reference "${sim_dir}/arty-demo1-reference")
        add_executable(
            arty-demo1-test
            EXCLUDE_FROM_ALL
            "${CMAKE_CURRENT_LIST_DIR}/../software/arty_demo1.cpp"
        )
        target_link_libraries(arty-demo1-test PRIVATE rd32-machine rd32-sim-io)
        target_include_directories(arty-demo1-test PRIVATE "${sim_dir}/arty-demo1-game-tp1")
        add_dependencies(arty-demo1-test arty-demo1-game-tp1)
        set_target_properties(
            arty-demo1-test
            PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${sim_dir}/arty-demo1-test"
        )
        add_custom_target(
            arty-demo1-test-inputs
            DEPENDS arty-demo1-test arty-demo1-game arty-demo1-game-lcd arty-demo1-reference
        )
        add_dependencies(doom-test-inputs arty-demo1-test-inputs)
        if(TARGET doomgeneric_demo1_reference)
            add_test(
                NAME doom.arty_demo1.guests
                COMMAND
                    "${CMAKE_COMMAND}" "-DCPU=${cpu_demo}" "-DTP1=${demo}" "-DLCD=${lcd_guest}" -P
                    "${CMAKE_CURRENT_LIST_DIR}/../firmware/check_arty_guests.cmake"
            )
            add_test(
                NAME doom.arty_demo1.cpu
                COMMAND arty-demo1-test cpu "${cpu_demo}" "${demo_reference}"
            )
            add_test(
                NAME doom.arty_demo1.tp1
                COMMAND arty-demo1-test tp1 "${demo}" "${demo_reference}"
            )
            set_tests_properties(
                doom.arty_demo1.cpu
                doom.arty_demo1.tp1
                doom.arty_demo1.guests
                PROPERTIES LABELS "doom;arty-demo1" TIMEOUT 300
            )
        endif()
        add_custom_target(
            check-arty-demo1-firmware
            COMMAND
                "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
                --no-tests=error -L "^arty-demo1$"
            DEPENDS arty-demo1-test-inputs
            USES_TERMINAL
            VERBATIM
        )
        add_custom_target(
            check-arty-demo1
            COMMAND
                "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
                --no-tests=error -R "^arty_demo1[.]host$"
            COMMAND
                "${sim_dir}/arty-game-sim/app/arty_game_sim" --demo1 "${demo}" "${demo_reference}"
            WORKING_DIRECTORY "${rom_dir}"
            DEPENDS check-arty-game arty-game-sim check-arty-demo1-firmware
            USES_TERMINAL
            VERBATIM
        )
        function(add_arty_demo1_benchmarks name simulator firmware display)
            set(benchmark "benchmark-${name}")
            get_target_property(guest "${firmware}" DOOM_CPU_FIRMWARE_ROM)
            set(runner "${sim_dir}/${simulator}/app/arty_game_sim")
            add_custom_target(
                ${benchmark}
                COMMAND "${runner}" --demo1-timed "${guest}"
                WORKING_DIRECTORY "${rom_dir}"
                DEPENDS ${simulator} ${firmware} arty-game-rom
                USES_TERMINAL
                VERBATIM
            )
            foreach(length IN ITEMS full short)
                set(options "")
                if(length STREQUAL "short")
                    set(options --short)
                endif()
                foreach(kind IN ITEMS benchmark profile)
                    set(target "${kind}-${name}-${length}")
                    set(output "${sim_dir}/${target}")
                    set(outputs "${output}/frames.csv" "${output}/receipt.json")
                    set(replay
                        "${Python3_EXECUTABLE}"
                        -B
                        "${CMAKE_CURRENT_LIST_DIR}/../firmware/check_arty_benchmark.py"
                        "${runner}"
                        "${guest}"
                        "${demo_reference}"
                        "${output}"
                        ${display}
                        ${options}
                    )
                    if(kind STREQUAL "profile")
                        list(APPEND replay --profile)
                        list(APPEND outputs "${output}/metrics.csv")
                    elseif(length STREQUAL "short")
                        add_test(
                            NAME doom.cached.${display}
                            COMMAND ${replay}
                            WORKING_DIRECTORY "${rom_dir}"
                        )
                        set_tests_properties(
                            doom.cached.${display}
                            PROPERTIES LABELS "doom;cached-ci" TIMEOUT 2280
                        )
                        add_dependencies(
                            doom-test-inputs
                            ${simulator}
                            ${firmware}
                            arty-game-rom
                            arty-demo1-reference
                        )
                    endif()
                    add_custom_target(
                        ${target}
                        COMMAND ${replay}
                        WORKING_DIRECTORY "${rom_dir}"
                        DEPENDS ${simulator} ${firmware} arty-game-rom arty-demo1-reference
                        BYPRODUCTS ${outputs}
                        USES_TERMINAL
                        VERBATIM
                    )
                endforeach()
            endforeach()
        endfunction()
        add_arty_demo1_benchmarks(arty-demo1-tp1 arty-game-sim arty-demo1-game-tp1 headless)
        set(lcd_capture "${sim_dir}/arty-lcd-game-sim/frame-1.rgb565")
        add_custom_target(
            check-arty-lcd-demo1
            COMMAND "${lcd_sim}" --demo1 "${lcd_guest}" "${demo_reference}" "${lcd_capture}"
            COMMAND
                "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/../firmware/check_arty_lcd.py"
                "${lcd_capture}" "${demo_reference}/frame-1.idx" "${doomgeneric_wad}"
            WORKING_DIRECTORY "${rom_dir}"
            DEPENDS check-arty-lcd arty-demo1-game-lcd arty-demo1-reference
            USES_TERMINAL
            VERBATIM
        )
        add_arty_demo1_benchmarks(arty-lcd-demo1 arty-lcd-game-sim arty-demo1-game-lcd lcd)
        add_test(
            NAME doom.cached.mismatch
            COMMAND
                "${Python3_EXECUTABLE}" -B
                "${CMAKE_CURRENT_LIST_DIR}/../firmware/check_arty_mismatch.py" "${lcd_sim}"
                "${lcd_guest}" "${demo_reference}"
            WORKING_DIRECTORY "${rom_dir}"
        )
        # Exercise BTN0 in standalone playback even when host-driven frames match.
        set(lcd_replay "${lcd_sim}" --demo1-replay "${lcd_guest}" "${demo_reference}")
        add_test(NAME doom.cached.replay COMMAND ${lcd_replay} WORKING_DIRECTORY "${rom_dir}")
        add_test(NAME doom.cached.wait COMMAND ${lcd_replay} --wait WORKING_DIRECTORY "${rom_dir}")
        set_tests_properties(
            doom.cached.mismatch
            doom.cached.replay
            doom.cached.wait
            PROPERTIES LABELS "doom;cached-ci" TIMEOUT 1320
        )
        add_custom_target(
            check-arty-lcd-replay
            COMMAND ${lcd_replay}
            COMMAND ${lcd_replay} --host
            COMMAND ${lcd_replay} --wait
            WORKING_DIRECTORY "${rom_dir}"
            DEPENDS arty-lcd-game-sim arty-game-rom arty-demo1-game-lcd arty-demo1-reference
            USES_TERMINAL
            VERBATIM
        )
        add_custom_target(
            check-arty-lcd-replay-full
            COMMAND ${lcd_replay} --full
            WORKING_DIRECTORY "${rom_dir}"
            DEPENDS arty-lcd-game-sim arty-game-rom arty-demo1-game-lcd arty-demo1-reference
            USES_TERMINAL
            VERBATIM
        )
        get_target_property(cpu_game arty-e1m1-game DOOM_CPU_FIRMWARE_ROM)
        get_target_property(game arty-e1m1-game-tp1 DOOM_CPU_FIRMWARE_ROM)
        set(reference "${sim_dir}/arty-e1m1-reference/frame.idx")
        # E1M1 exercises single-tic startup and a DDR stack. DEMO1 uses scratch SRAM.
        set(e1m1_inputs "${game}" "${reference}" --require-tp1)
        set(e1m1_tp1 "${sim_dir}/arty-game-sim/app/arty_game_sim" --game ${e1m1_inputs})
        set(e1m1_small "${sim_dir}/arty-game-small-sim/app/arty_game_sim" --game ${e1m1_inputs})
        if(TARGET doomgeneric_e1m1_reference)
            add_test(NAME doom.cached.e1m1 COMMAND ${e1m1_tp1} WORKING_DIRECTORY "${rom_dir}")
            add_test(
                NAME doom.cached.e1m1-small
                COMMAND ${e1m1_small}
                WORKING_DIRECTORY "${rom_dir}"
            )
            set_tests_properties(
                doom.cached.e1m1
                doom.cached.e1m1-small
                PROPERTIES LABELS "doom;cached-ci" TIMEOUT 600
            )
            add_dependencies(
                doom-test-inputs
                arty-game-sim
                arty-game-small-sim
                arty-game-rom
                arty-e1m1-game-tp1
                arty-e1m1-reference
            )
        endif()
        add_custom_target(
            check-arty-e1m1-game
            COMMAND "${boot}" --boot-smoke "${smoke}"
            COMMAND "${sim_dir}/arty-game-sim/app/arty_game_sim" --game "${cpu_game}" "${reference}"
            COMMAND ${e1m1_tp1}
            WORKING_DIRECTORY "${rom_dir}"
            DEPENDS
                check-arty-game
                arty-game-sim
                arty-e1m1-game
                arty-e1m1-game-tp1
                arty-e1m1-reference
            USES_TERMINAL
            VERBATIM
        )
        add_custom_target(
            check-arty-e1m1-small-cache
            COMMAND ${e1m1_small}
            WORKING_DIRECTORY "${rom_dir}"
            DEPENDS arty-game-small-sim arty-e1m1-game-tp1 arty-e1m1-reference arty-game-rom
            USES_TERMINAL
            VERBATIM
        )
    endif()
endblock()

block()
    ExternalProject_Get_Property(verilator INSTALL_DIR)
    set(dir "${PROJECT_BINARY_DIR}/targets/power-meter")
    set(flags -CFLAGS -std=c++20)
    if(CMAKE_OSX_SYSROOT)
        list(
            APPEND flags
            -CFLAGS
            "-isysroot ${CMAKE_OSX_SYSROOT}"
            -LDFLAGS
            "-isysroot ${CMAKE_OSX_SYSROOT}"
        )
    elseif(CMAKE_HOST_SYSTEM_NAME STREQUAL "Linux")
        # Verilator's queue assertion calls __atomic_is_lock_free with Clang and libstdc++.
        list(APPEND flags -LDFLAGS -latomic)
    endif()
    add_custom_target(power-meter-test-inputs)
    add_dependencies(rtl-firmware-test-inputs power-meter-test-inputs)
    foreach(bench IN ITEMS meter drp)
        if(bench STREQUAL "meter")
            set(block power_meter)
            set(test check.sv)
        else()
            set(block arty_xadc)
            set(test drp.sv)
        endif()
        get_property(source GLOBAL PROPERTY DOOM_CPU_RTL_BLOCK.${block}.SOURCES)
        set(tb "${CMAKE_CURRENT_LIST_DIR}/power_meter/${test}")
        set(exe "${dir}/${bench}/${bench}_check")
        add_custom_command(
            OUTPUT "${exe}"
            COMMAND
                "${INSTALL_DIR}/bin/verilator" --binary ${flags} -j 2 --Mdir "${dir}/${bench}"
                -I${dir} --top-module "${bench}_check" -o "${exe}" ${source} "${tb}"
            DEPENDS verilator ${source} "${tb}" "${dir}/meter_regs.vh"
            VERBATIM
        )
        add_custom_target(power-${bench}-bench DEPENDS "${exe}")
        add_dependencies(power-meter-test-inputs power-${bench}-bench)
        add_test(NAME arty_power_tft.${bench} COMMAND "${exe}")
        set_tests_properties(
            arty_power_tft.${bench}
            PROPERTIES LABELS "rtl-firmware;arty-ci" TIMEOUT 10
        )
    endforeach()
endblock()
