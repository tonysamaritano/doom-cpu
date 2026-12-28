cmake_minimum_required(VERSION 3.28)
include("${CMAKE_CURRENT_LIST_DIR}/../../cmake/Design.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/../../cmake/designs/ArtyGame.cmake")

# Exercise the real Arty map resolver. Check the reason, so a missing
# prerequisite cannot masquerade as rejection of a bad hardware profile.
function(expect_rejection case pattern)
    execute_process(
        COMMAND "${CMAKE_COMMAND}" "-DCASE=${case}" -P "${CMAKE_CURRENT_LIST_FILE}"
        RESULT_VARIABLE status
        ERROR_VARIABLE error
    )
    if(status EQUAL 0 OR NOT error MATCHES "${pattern}")
        message(FATAL_ERROR "Expected '${pattern}' for ${case}, got ${status}: ${error}")
    endif()
endfunction()

if(NOT CASE)
    # Preserve all eight original slots and the byte-for-byte output of
    # the bare-metal linker, assembly and C maps from before the console.
    get_property(layout GLOBAL PROPERTY DOOM_CPU_MAP.arty.HEADER)
    string(SHA256 rtl_digest "${layout}")
    if(NOT rtl_digest STREQUAL "ba5ce9cbbbbc40e568e15d58ad1c028adc9f6e6d60860c39e96af9cd3ef14a80")
        message(FATAL_ERROR "Changed bare-metal cached window table")
    endif()
    set(maps "")
    foreach(
        profile
        IN
        ITEMS arty-boot e1m1 e1m1-tp1 demo1 demo1-tp1 demo1-lcd
    )
        foreach(field IN ITEMS C_HEADER ASM REGIONS)
            get_property(text GLOBAL PROPERTY "DOOM_CPU_SOC.rd32imd-${profile}.${field}")
            string(APPEND maps "${text}")
        endforeach()
    endforeach()
    string(SHA256 software_digest "${maps}")
    if(
        NOT software_digest STREQUAL "4c0ad3605180bf709d4a9cef38eaf14ab3215f6f93b79c2e21825b5fc991cffd"
    )
        message(FATAL_ERROR "Changed bare-metal firmware maps")
    endif()
    get_property(console GLOBAL PROPERTY DOOM_CPU_SOC.rd32imd-console.INSTANCES)
    get_property(console_lcd GLOBAL PROPERTY DOOM_CPU_SOC.rd32imd-console-lcd.INSTANCES)
    get_property(header GLOBAL PROPERTY DOOM_CPU_SOC.rd32imd-console.C_HEADER)
    doom_cpu_resolve_design(cached_soc console irq)
    doom_cpu_resolve_design(cached_soc console-shallow-lcd shallow)
    if(
        NOT inputs IN_LIST console
        OR NOT inputs IN_LIST console_lcd
        OR NOT header MATCHES "#define INPUTS_BASE \\(1073742064\\)"
        OR NOT header MATCHES "#define INPUTS_SIZE \\(4\\)"
        OR NOT header MATCHES "#define INPUTS_BITS \\(9\\)"
        OR NOT "INPUTS_BITS=9" IN_LIST irq_PARAMETERS
        OR NOT "INPUTS_BITS=9" IN_LIST shallow_PARAMETERS
    )
        message(FATAL_ERROR "Incorrect console input binding")
    endif()
    if(
        NOT irq_timer IN_LIST console
        OR NOT CACHED_CONSOLE IN_LIST irq_DEFINES
        OR lcd IN_LIST console
        OR NOT lcd IN_LIST console_lcd
        OR NOT irq_timer IN_LIST console_lcd
        OR NOT header MATCHES "#define IRQ_TIMER_BASE \\(1073742016\\)"
        OR NOT header MATCHES "#define IRQ_TIMER \\(1\\)"
        OR NOT header MATCHES "#define IRQ_TIMER_HZ \\(65000000\\)"
        OR NOT header MATCHES "#define IRQ_UART_RX_DEPTH \\(64\\)"
        OR NOT header MATCHES "#define IRQ_UART_RX_TRIGGER \\(16\\)"
        OR NOT header MATCHES "#define IRQ_UART_TX_DEPTH \\(32\\)"
        OR NOT header MATCHES "#define IRQ_UART_TX_TRIGGER \\(8\\)"
        OR NOT header MATCHES "#define IRQ_UART_TX_IDLE \\(16\\)"
        OR NOT "UART0_TX_DEPTH=32" IN_LIST irq_PARAMETERS
        OR NOT "UART0_TX_TRIGGER=8" IN_LIST irq_PARAMETERS
        OR NOT "UART0_TX_DEPTH=32" IN_LIST shallow_PARAMETERS
        OR NOT "UART0_TX_TRIGGER=8" IN_LIST shallow_PARAMETERS
        OR NOT "UART0_RX_TRIGGER=16" IN_LIST irq_PARAMETERS
        OR NOT "UART0_RX_TRIGGER=16" IN_LIST shallow_PARAMETERS
        OR NOT "UART0_RX_DEPTH=32" IN_LIST shallow_PARAMETERS
        OR NOT "ENABLE_LCD=1" IN_LIST shallow_PARAMETERS
        OR NOT header MATCHES "#define IRQ_UART_RX \\(2\\)"
        OR NOT header MATCHES "#define IRQ_UART_TX \\(4\\)"
        OR NOT header MATCHES "#define IRQ_UART_ERROR \\(8\\)"
    )
        message(FATAL_ERROR "Incorrect console interrupt binding")
    endif()
    get_property(headless GLOBAL PROPERTY DOOM_CPU_SOC.arty-game.INSTANCES)
    get_property(panel GLOBAL PROPERTY DOOM_CPU_SOC.arty-lcd.INSTANCES)
    get_property(software GLOBAL PROPERTY DOOM_CPU_SOC.rd32imd-demo1.INSTANCES)
    get_property(baud GLOBAL PROPERTY DOOM_CPU_SOC.arty-boot.UART0_BAUD)
    doom_cpu_resolve_design(cached_soc boot boot)
    if(
        lcd IN_LIST headless
        OR irq_timer IN_LIST headless
        OR irq_timer IN_LIST panel
        OR inputs IN_LIST headless
        OR inputs IN_LIST panel
        OR CACHED_CONSOLE IN_LIST boot_DEFINES
        OR NOT lcd IN_LIST panel
        OR NOT tp1 IN_LIST headless
        OR tp1 IN_LIST software
        OR NOT baud EQUAL 500000
        OR NOT "UART0_BAUD=${baud}" IN_LIST boot_PARAMETERS
        OR NOT "CLOCK_HZ=65000000" IN_LIST boot_PARAMETERS
    )
        message(FATAL_ERROR "Incorrect cached hardware selections or firmware exposure")
    endif()
    expect_rejection(board_pc "RESET_PC=")
    expect_rejection(board_baud "UART0_BAUD=115200")
    expect_rejection(board_console "UART0_RX_DEPTH=8")
    _doom_cpu_game_model(small-boot 0 I_INDEX_BITS=7)
    _doom_cpu_arty_game_board(small-board small-boot)
    get_property(board GLOBAL PROPERTY DOOM_CPU_DESIGN.arty_a7_game.CONFIG.small-board.PARAMETERS)
    if(NOT "I_INDEX_BITS=7" IN_LIST board)
        message(FATAL_ERROR "Board dropped the model's instruction cache size")
    endif()
    expect_rejection(no_mac "picture sender requires an Ethernet MAC")
    expect_rejection(parameter "Unknown SoC top parameter")
    expect_rejection(enable "Expected a binary device enable")
    expect_rejection(partial "must expose all")
    expect_rejection(duplicate "Duplicate SoC profile")
    expect_rejection(alternate "Fixed layout and explicit windows conflict")
    expect_rejection(repeated "Duplicate SoC top parameter")
    expect_rejection(alias "absent from hardware")
    expect_rejection(panel "absent from hardware")
    expect_rejection(timer "absent from hardware")
    expect_rejection(inputs "absent from hardware")
    expect_rejection(variant "Unknown map variant")
    expect_rejection(link "Unknown hardware profile")
    expect_rejection(binding "does not bind")
    expect_rejection(unknown "Unknown MMIO instance")
    expect_rejection(overlap "Overlapping MMIO windows")
    expect_rejection(unaligned "Invalid 32-bit MMIO window")
    expect_rejection(missized "requires 64 bytes, got 32")
    expect_rejection(block "requires 'texel_pipeline_v1'")
    expect_rejection(foreign "Unsupported cached port")
    expect_rejection(missing "Missing cached ports")
    expect_rejection(outside "outside 'ddr'")
    expect_rejection(sibling "Overlapping MMIO windows")
    return()
endif()

get_property(windows GLOBAL PROPERTY DOOM_CPU_MAP.arty.WINDOWS)
list(REMOVE_ITEM windows tp1)
if(CASE STREQUAL "board_pc")
    _doom_cpu_arty_game_board(trial small)
    return()
elseif(CASE STREQUAL "board_baud")
    _doom_cpu_game_model(bad 0 UART0_BAUD=115200)
    _doom_cpu_arty_game_board(trial bad)
    return()
elseif(CASE STREQUAL "board_console")
    _doom_cpu_game_model(bad 0 UART0_RX_DEPTH=8)
    _doom_cpu_arty_game_board(trial bad)
    return()
elseif(CASE STREQUAL "no_mac")
    _cached_map(bad arty_console STREAM)
elseif(CASE STREQUAL "parameter")
    _doom_cpu_game_model(bad 0 UNKNOWN_OVERRIDE=1)
elseif(CASE STREQUAL "enable")
    _doom_cpu_game_model(bad 0 ENABLE_LCD=2)
elseif(CASE STREQUAL "partial")
    doom_cpu_add_soc_view(arty-game HARDWARE arty-game MEMORIES arty_sram)
elseif(CASE STREQUAL "duplicate")
    doom_cpu_add_soc_view(rd32i-base HARDWARE rd32i-base MEMORIES rom0)
elseif(CASE STREQUAL "alternate")
    doom_cpu_add_soc_hardware(bad DESIGN cached_soc CONFIG bad CORE rd32imd-arty-ddr WINDOWS rom0)
elseif(CASE STREQUAL "repeated")
    _doom_cpu_game_model(bad 0 RESET_PC=16)
elseif(CASE STREQUAL "alias")
    doom_cpu_add_soc_view(bad HARDWARE arty-game MEMORIES sram0)
elseif(CASE STREQUAL "panel")
    doom_cpu_add_soc_view(bad HARDWARE arty-game PERIPHERALS lcd)
elseif(CASE STREQUAL "timer")
    doom_cpu_add_soc_view(bad HARDWARE arty-game PERIPHERALS irq_timer)
elseif(CASE STREQUAL "inputs")
    doom_cpu_add_soc_view(bad HARDWARE arty-game PERIPHERALS inputs)
elseif(CASE STREQUAL "variant")
    doom_cpu_add_soc_hardware(
        bad
        DESIGN cached_soc
        CONFIG bad
        CORE ${ARTY_GAME_CPU}
        MAP_VARIANT unknown
    )
elseif(CASE STREQUAL "link")
    doom_cpu_add_soc_view(bad HARDWARE rd32imd-demo1 MEMORIES scratch)
elseif(CASE STREQUAL "binding")
    set_property(GLOBAL PROPERTY DOOM_CPU_SOC_RTL_INSTANCE.cached_soc.perf.IMPLEMENTATION missing)
    _doom_cpu_game_model(bad 0)
elseif(CASE STREQUAL "overlap")
    doom_cpu_add_mmio_instance(test texel_pipeline_v1 0x40000000 64 RTL_INSTANCE tp1)
elseif(CASE STREQUAL "unaligned")
    doom_cpu_add_mmio_instance(test texel_pipeline_v1 0x40000044 64 RTL_INSTANCE tp1)
elseif(CASE STREQUAL "missized")
    doom_cpu_add_mmio_instance(test texel_pipeline_v1 0x40000040 32 RTL_INSTANCE tp1)
elseif(CASE STREQUAL "block")
    doom_cpu_add_mmio_instance(test uart 0x40000040 64 RTL_INSTANCE tp1)
elseif(CASE STREQUAL "foreign")
    doom_cpu_add_mmio_instance(test texel_pipeline_v1 0x40000040 64)
elseif(CASE STREQUAL "outside")
    doom_cpu_add_soc_slice(test ddr 0x10000000 4096)
elseif(CASE STREQUAL "sibling")
    doom_cpu_add_soc_slice(test ddr 0x02000000 4096)
endif()
if(NOT CASE STREQUAL "missing")
    list(APPEND windows test)
endif()
doom_cpu_cached_windows(bad-arty ${windows})
