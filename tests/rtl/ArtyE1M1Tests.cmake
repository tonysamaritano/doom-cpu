include("${PROJECT_SOURCE_DIR}/cmake/flows/simulation/VerilatorOptions.cmake")
block()
    ExternalProject_Get_Property(verilator INSTALL_DIR)
    set(verilator "${INSTALL_DIR}/bin/verilator")
    ExternalProject_Get_Property(yosys INSTALL_DIR)
    set(cells "${INSTALL_DIR}/share/yosys/xilinx")
    foreach(config IN ITEMS default lcd)
        if(config STREQUAL "lcd")
            set(name arty_lcd)
        else()
            set(name arty_e1m1)
        endif()
        set(lint "${PROJECT_BINARY_DIR}/targets/${name}-lint")
        file(MAKE_DIRECTORY "${lint}")
        doom_cpu_resolve_design(arty_a7_e1m1 ${config} board)
        list(APPEND lint_sources ${board_SOURCES})
        doom_cpu_verilator_options(board options)
        add_test(
            NAME ${name}.lint
            COMMAND
                "${verilator}" --lint-only --timescale 1ps/1ps --top-module "${board_TOP}" --Mdir
                "${lint}" ${options} "${CMAKE_CURRENT_LIST_DIR}/ddr3_lint/third_party.vlt" -v
                "${cells}/cells_sim.v" -v "${cells}/cells_xtra.v" ${board_SOURCES}
            WORKING_DIRECTORY "${lint}"
        )
    endforeach()
    set(rom_dir "${PROJECT_BINARY_DIR}/targets/arty-e1m1-rom")
    get_target_property(reset_guest arty-reset-guest DOOM_CPU_FIRMWARE_ROM)
    set(probe "${PROJECT_BINARY_DIR}/targets/arty-reset-sim/app/arty_reset_test")
    add_test(NAME arty_reset.sequence COMMAND "${probe}" "${reset_guest}")
    add_test(NAME arty_reset.control COMMAND "${probe}" "${reset_guest}" --broken)
    set_tests_properties(
        arty_reset.sequence
        arty_reset.control
        PROPERTIES WORKING_DIRECTORY "${rom_dir}" LABELS rtl-firmware TIMEOUT 180
    )
    add_dependencies(rtl-firmware-test-inputs arty-reset-sim arty-reset-guest)
    set(sim_dir "${PROJECT_BINARY_DIR}/targets")
    set(boot "${sim_dir}/arty-e1m1-sim/app/arty_e1m1_sim")
    set(lcd_sim "${sim_dir}/arty-lcd-game-sim/app/arty_e1m1_sim")
    doom_cpu_add_fpga_rom(arty-map-rom arty-map rd32imd-arty-boot)
    get_target_property(map_image arty-map DOOM_CPU_FIRMWARE_ROM)
    add_test(NAME arty_e1m1.map COMMAND "${boot}" --map "${map_image}")
    add_test(NAME arty_lcd.map COMMAND "${lcd_sim}" --map "${map_image}")
    set_tests_properties(
        arty_e1m1.map
        arty_lcd.map
        PROPERTIES WORKING_DIRECTORY "${sim_dir}/arty-map-rom" LABELS rtl-firmware TIMEOUT 30
    )
    get_target_property(smoke arty-e1m1-smoke DOOM_CPU_FIRMWARE_ROM)
    add_test(
        NAME arty_e1m1.boot
        COMMAND "${boot}" --boot-smoke "${smoke}" --handshake-only
        WORKING_DIRECTORY "${rom_dir}"
    )
    doom_cpu_add_fpga_rom(arty-e1m1-data-rom arty-e1m1-data rd32imd-arty-boot)
    add_test(
        NAME arty_e1m1.data
        COMMAND "${boot}" --data-port
        WORKING_DIRECTORY "${sim_dir}/arty-e1m1-data-rom"
    )
    set_tests_properties(arty_e1m1.boot arty_e1m1.data PROPERTIES LABELS rtl-firmware)
    add_dependencies(
        rtl-firmware-test-inputs
        arty-e1m1-sim
        arty-e1m1-smoke
        arty-e1m1-rom
        arty-e1m1-data-rom
        arty-map-rom
    )
    add_custom_target(
        check-arty-e1m1
        COMMAND
            "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
            --no-tests=error -R
            "^(arty_cache[.]|arty_graphics[.]regression$|arty_e1m1[.]|arty_a7[.]packaging$)"
        DEPENDS
            arty-e1m1-sim
            arty-e1m1-smoke
            arty-e1m1-rom
            arty-e1m1-data-rom
            arty-map-rom
            arty-cache-sim
            arty-graphics-sim
            arty-e1m1-synth
            async-fifo-proof
            risc-doom-core-${ARTY_E1M1_CPU}-proof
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
    set_tests_properties(arty_lcd.bars PROPERTIES LABELS rtl-firmware TIMEOUT 180)
    add_dependencies(rtl-firmware-test-inputs arty-lcd-bars arty-lcd-game-sim)
    # Board lint reads the prepared DDR controller and the Yosys Xilinx models.
    # Generic estimates stop below the wrapper, with no FPGA mapping or route.
    add_custom_target(
        check-arty-ci
        COMMAND
            "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
            --no-tests=error -R
            "^(arty_e1m1[.](boot|data|lint|map)|arty_lcd[.](bars|lint|map)|arty_reset[.](sequence|control)|synthesis[.]cached[.](boot|lcd-boot))$"
        DEPENDS
            verilator
            yosys
            ${lint_sources}
            arty-boot-logic-estimate
            arty-lcd-boot-logic-estimate
            arty-reset-guest
            arty-reset-sim
            arty-e1m1-sim
            arty-e1m1-smoke
            arty-e1m1-rom
            arty-e1m1-data-rom
            arty-map-rom
            arty-lcd-bars
            arty-lcd-game-sim
        USES_TERMINAL
        VERBATIM
    )
    add_custom_target(
        check-arty-lcd
        COMMAND
            "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
            --no-tests=error -R
            "^(arty_lcd[.]|arty_graphics[.]lcd$|arty_cache[.]|arty_a7[.]packaging$|arty_demo1[.]host$|arty_e1m1[.]host$)"
        DEPENDS
            arty-lcd-bars
            arty-lcd-game-sim
            arty-e1m1-rom
            arty-map-rom
            arty-graphics-lcd-sim
            arty-cache-sim
            arty-lcd-synth
            async-fifo-proof
            risc-doom-core-${ARTY_E1M1_CPU}-proof
            texel-pipeline-v1-proof
        USES_TERMINAL
        VERBATIM
    )
    # Full serial transfers and game startup take minutes in Verilator.
    if(TARGET arty-e1m1-game-tp1)
        get_target_property(demo arty-demo1-game-tp1 DOOM_CPU_FIRMWARE_ROM)
        get_target_property(cpu_demo arty-demo1-game DOOM_CPU_FIRMWARE_ROM)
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
            DEPENDS arty-demo1-test arty-demo1-game arty-demo1-reference
        )
        add_dependencies(doom-test-inputs arty-demo1-test-inputs)
        if(TARGET doomgeneric_demo1_reference)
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
                PROPERTIES LABELS doom TIMEOUT 300
            )
        endif()
        add_custom_target(
            check-arty-demo1-firmware
            COMMAND
                "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
                --no-tests=error -R "^doom[.]arty_demo1[.]"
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
                "${sim_dir}/arty-e1m1-game-sim/app/arty_e1m1_sim" --demo1 "${demo}"
                "${demo_reference}"
            WORKING_DIRECTORY "${rom_dir}"
            DEPENDS check-arty-e1m1 arty-e1m1-game-sim check-arty-demo1-firmware
            USES_TERMINAL
            VERBATIM
        )
        add_custom_target(
            benchmark-arty-demo1-tp1
            COMMAND "${sim_dir}/arty-e1m1-game-sim/app/arty_e1m1_sim" --demo1-timed "${demo}"
            WORKING_DIRECTORY "${rom_dir}"
            DEPENDS arty-e1m1-game-sim arty-demo1-game-tp1 arty-e1m1-rom
            USES_TERMINAL
            VERBATIM
        )
        get_target_property(lcd_guest arty-demo1-game-lcd DOOM_CPU_FIRMWARE_ROM)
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
        add_custom_target(
            benchmark-arty-lcd-demo1
            COMMAND "${lcd_sim}" --demo1-timed "${lcd_guest}"
            WORKING_DIRECTORY "${rom_dir}"
            DEPENDS arty-lcd-game-sim arty-demo1-game-lcd arty-e1m1-rom
            USES_TERMINAL
            VERBATIM
        )
        get_target_property(cpu_game arty-e1m1-game DOOM_CPU_FIRMWARE_ROM)
        get_target_property(game arty-e1m1-game-tp1 DOOM_CPU_FIRMWARE_ROM)
        set(reference "${sim_dir}/arty-e1m1-reference/frame.idx")
        add_custom_target(
            check-arty-e1m1-game
            COMMAND "${boot}" --boot-smoke "${smoke}"
            COMMAND
                "${sim_dir}/arty-e1m1-game-sim/app/arty_e1m1_sim" --game "${cpu_game}"
                "${reference}"
            COMMAND
                "${sim_dir}/arty-e1m1-game-sim/app/arty_e1m1_sim" --game "${game}" "${reference}"
                --require-tp1
            WORKING_DIRECTORY "${rom_dir}"
            DEPENDS
                check-arty-e1m1
                arty-e1m1-game-sim
                arty-e1m1-game
                arty-e1m1-game-tp1
                arty-e1m1-reference
            USES_TERMINAL
            VERBATIM
        )
        add_custom_target(
            check-arty-e1m1-small-cache
            COMMAND
                "${sim_dir}/arty-e1m1-small-sim/app/arty_e1m1_sim" --game "${game}" "${reference}"
                --require-tp1
            WORKING_DIRECTORY "${rom_dir}"
            DEPENDS arty-e1m1-small-sim arty-e1m1-game-tp1 arty-e1m1-reference arty-e1m1-rom
            USES_TERMINAL
            VERBATIM
        )
    endif()
endblock()
