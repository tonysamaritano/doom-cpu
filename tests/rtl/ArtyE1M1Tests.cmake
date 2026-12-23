include("${PROJECT_SOURCE_DIR}/cmake/flows/simulation/VerilatorOptions.cmake")
block()
    ExternalProject_Get_Property(verilator INSTALL_DIR)
    set(verilator "${INSTALL_DIR}/bin/verilator")
    ExternalProject_Get_Property(yosys INSTALL_DIR)
    set(cells "${INSTALL_DIR}/share/yosys/xilinx")
    set(lint "${PROJECT_BINARY_DIR}/targets/arty-e1m1-lint")
    file(MAKE_DIRECTORY "${lint}")
    doom_cpu_resolve_design(arty_a7_e1m1 default board)
    doom_cpu_verilator_options(board options)
    add_test(
        NAME arty_e1m1.lint
        COMMAND
            "${verilator}" --lint-only --timescale 1ps/1ps --top-module "${board_TOP}" --Mdir
            "${lint}" ${options} "${CMAKE_CURRENT_LIST_DIR}/ddr3_lint/third_party.vlt" -v
            "${cells}/cells_sim.v" -v "${cells}/cells_xtra.v" ${board_SOURCES}
        WORKING_DIRECTORY "${lint}"
    )
    set(rom_dir "${PROJECT_BINARY_DIR}/targets/arty-e1m1-rom")
    set(sim_dir "${PROJECT_BINARY_DIR}/targets")
    set(boot "${sim_dir}/arty-e1m1-sim/app/arty_e1m1_sim")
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
    )
    add_custom_target(
        check-arty-e1m1
        COMMAND
            "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
            --no-tests=error -R
            "^(arty_cache[.]|arty_graphics[.]|arty_e1m1[.]|arty_a7[.]packaging$)"
        DEPENDS
            arty-e1m1-sim
            arty-e1m1-smoke
            arty-e1m1-rom
            arty-e1m1-data-rom
            arty-cache-sim
            arty-graphics-sim
            arty-e1m1-synth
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
