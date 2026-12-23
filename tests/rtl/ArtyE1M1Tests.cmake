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
    set_tests_properties(arty_e1m1.boot PROPERTIES LABELS rtl-firmware)
    add_dependencies(rtl-firmware-test-inputs arty-e1m1-sim arty-e1m1-smoke arty-e1m1-rom)
    add_custom_target(
        check-arty-e1m1
        COMMAND
            "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
            --no-tests=error -R "^(arty_cache[.]|arty_e1m1[.]|arty_a7[.]packaging$)"
        DEPENDS
            arty-e1m1-sim
            arty-e1m1-smoke
            arty-e1m1-rom
            arty-cache-sim
            arty-e1m1-synth
            risc-doom-core-${ARTY_E1M1_CPU}-proof
            texel-pipeline-v1-proof
        USES_TERMINAL
        VERBATIM
    )
    # Full serial transfers and game startup take minutes in Verilator.
    if(TARGET arty-e1m1-game-tp1)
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
