cmake_minimum_required(VERSION 3.28)
# Give the Autoconf and CMake sub-builds the same SDK on a fresh macOS build.
if(CMAKE_HOST_APPLE AND NOT DEFINED ENV{SDKROOT})
    set(CMAKE_OSX_SYSROOT macosx CACHE STRING "macOS SDK")
endif()
project(doom_cpu LANGUAGES C CXX)

set(DOOM_CPU_DOWNLOAD_DIR "${PROJECT_BINARY_DIR}/downloads")
set(DOOM_CPU_TOOLCHAIN_DIR "${PROJECT_BINARY_DIR}/toolchain")

if(DOOM_CPU_CACHED_RTL_TOOLS)
    include(cmake/CachedRtlTools.cmake)
else()
    include(cmake/Verilator.cmake)
    include(cmake/Yosys.cmake)
endif()
include(cmake/OpenXC7.cmake)
include(cmake/LLVM.cmake)
include(cmake/RD32ILibc.cmake)

include(CTest)
if(BUILD_TESTING)
    include(cmake/Icarus.cmake)
endif()
include(cmake/Design.cmake)
include(cmake/designs/Pong.cmake)
include(cmake/designs/Uart.cmake)
include(cmake/designs/IrqTimer.cmake)
include(cmake/designs/InputLevels.cmake)
include(cmake/designs/Spi.cmake)
include(cmake/designs/TxDma.cmake)
include(cmake/designs/TexelPipeline.cmake)
include(cmake/designs/RiscDoomExecute.cmake)
include(cmake/designs/RiscDoomDecode.cmake)
include(cmake/designs/RiscDoomRegfile.cmake)
include(cmake/designs/RiscDoomFetch.cmake)
include(cmake/designs/RiscDoomLsu.cmake)
include(cmake/designs/RiscDoomCore.cmake)
include(cmake/designs/RiscDoomSoc.cmake)
include(cmake/designs/RiscDoomChip.cmake)
include(cmake/designs/ArtyA7.cmake)
include(cmake/designs/ArtyGame.cmake)
include(cmake/designs/ArtyA7Lights.cmake)
include(cmake/designs/ArtyA7Ddr3.cmake)
include(cmake/flows/Simulation.cmake)
include(tests/rtl/async_fifo/Proof.cmake)
include(tests/rtl/arty_cache/Proof.cmake)
include(tests/rtl/arty_decode/Proof.cmake)
include(tests/rtl/arty_graphics/formal/Proof.cmake)
include(tests/rtl/arty_perf/Proof.cmake)
include(tests/rtl/arty_reset/Proof.cmake)
include(tests/rtl/irq_timer/Proof.cmake)
include(tests/rtl/input_levels/Proof.cmake)
include(tests/rtl/indexed_scanout/Proof.cmake)
include(tests/rtl/flash_reader/Proof.cmake)
include(tests/rtl/risc_doom/core/Proof.cmake)
include(tests/rtl/risc_doom/fetch/Proof.cmake)
include(tests/rtl/risc_doom/muldiv/Proof.cmake)
include(tests/rtl/uart/Proof.cmake)

doom_cpu_add_simulation(sram-arbiter-sim DESIGN sram_arbiter CONFIG default)
doom_cpu_add_simulation(texel-colormap-cache-sim DESIGN texel_colormap_cache CONFIG default)
doom_cpu_add_simulation(texel-pipeline-sim DESIGN texel_pipeline CONFIG default)
doom_cpu_add_simulation(texel-pipeline-v1-sim DESIGN texel_pipeline_v1 CONFIG default)
doom_cpu_add_simulation(texel-pipeline-no-combine-sim DESIGN texel_pipeline CONFIG no-combine)
doom_cpu_add_simulation(risc-doom-lsu-sim DESIGN risc_doom_lsu CONFIG default)
foreach(config IN ITEMS registered-load registered-offer registered-load-offer)
    doom_cpu_add_simulation(risc-doom-lsu-${config}-sim DESIGN risc_doom_lsu CONFIG ${config})
endforeach()
# Every fetch configuration gets the same protocol regression and proof.
get_property(fetch_configs GLOBAL PROPERTY DOOM_CPU_DESIGN.risc_doom_fetch.CONFIGS)
foreach(config IN LISTS fetch_configs)
    set(name risc-doom-fetch)
    if(NOT config STREQUAL "default")
        string(APPEND name "-${config}")
    endif()
    doom_cpu_add_simulation(${name}-sim DESIGN risc_doom_fetch CONFIG ${config})
    doom_cpu_add_fetch_proof(${name}-proof ${config})
endforeach()
doom_cpu_add_simulation(risc-doom-regfile-sim DESIGN risc_doom_regfile CONFIG default)
doom_cpu_add_simulation(risc-doom-decode-sim DESIGN risc_doom_decode CONFIG default)
doom_cpu_add_simulation(
    risc-doom-decode-extension-port-sim
    DESIGN risc_doom_decode
    CONFIG extension-port
)
doom_cpu_add_simulation(risc-doom-execute-sim DESIGN risc_doom_execute CONFIG default)
doom_cpu_add_simulation(risc-doom-alu-sim DESIGN risc_doom_alu CONFIG default)
doom_cpu_add_simulation(risc-doom-muldiv-sim DESIGN risc_doom_muldiv CONFIG default)
doom_cpu_add_simulation(risc-doom-muldiv-dfix-sim DESIGN risc_doom_muldiv CONFIG dfix)
doom_cpu_add_simulation(risc-doom-muldiv-radix2-sim DESIGN risc_doom_muldiv CONFIG radix2)
doom_cpu_add_simulation(risc-doom-muldiv-radix2-dfix-sim DESIGN risc_doom_muldiv CONFIG radix2-dfix)
doom_cpu_add_simulation(
    risc-doom-muldiv-pipelined-final-div19-dfix-sim
    DESIGN risc_doom_muldiv
    CONFIG pipelined-final-div19-dfix
)
# Every distinct core configuration, including ablations and ladder rungs,
# runs the base core regressions and the induction proofs once.
doom_cpu_core_regression_profiles(core_configs)
foreach(profile IN LISTS core_configs)
    get_property(aliases GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${profile}.CONFIG_ALIASES")
    if("default" IN_LIST aliases)
        set(config default)
        set(name risc-doom-core)
    else()
        set(config "${profile}")
        set(name "risc-doom-core-${profile}")
    endif()
    doom_cpu_add_simulation(${name}-sim DESIGN risc_doom_core CONFIG ${config})
    doom_cpu_add_core_proof(${name}-proof ${config})
endforeach()
include(sim/rd32i/Runner.cmake)
get_property(bench_profiles GLOBAL PROPERTY DOOM_CPU_INDEX_BENCH_PROFILES)
foreach(profile IN LISTS bench_profiles)
    doom_cpu_add_firmware_runner(
        ${profile}-sim
        ${profile}
        APP sim/doom-index-bench
        EXECUTABLE doom_index_bench
    )
endforeach()
get_property(ladders GLOBAL PROPERTY DOOM_CPU_CORE_LADDERS)
include(cmake/Firmware.cmake)
include(cmake/RD32IBuiltins.cmake)
add_subdirectory(sim/common "${PROJECT_BINARY_DIR}/targets/rd32-sim-common")
add_subdirectory(sim/interpreter)
add_subdirectory(src/doom-poc)
add_subdirectory(src/doom-stream "${PROJECT_BINARY_DIR}/targets/doom-stream")
if(BUILD_TESTING)
    include(tests/firmware/Tests.cmake)
    add_test(
        NAME soc.profiles
        COMMAND "${CMAKE_COMMAND}" -P "${PROJECT_SOURCE_DIR}/tests/cmake/SocProfiles.cmake"
    )
    include(tests/cmake/SocProfileCases.cmake)
endif()
include(firmware/Images.cmake)
include(tests/firmware/NuttXLane.cmake)
add_subdirectory(firmware/nuttx)

include(cmake/flows/Xc7.cmake)
doom_cpu_add_simulation(arty-a7-lights-sim DESIGN arty_a7_lights CONFIG default)
doom_cpu_add_xc7_synthesis(arty-a7-lights-synth DESIGN arty_a7_lights CONFIG default)
doom_cpu_add_fpga_rom(arty-a7-rom uart-echo rd32i-base)
doom_cpu_add_simulation(arty-a7-sim DESIGN arty_a7 CONFIG rd32i-base ROM arty-a7-rom)
doom_cpu_add_xc7_synthesis(arty-a7-synth DESIGN arty_a7 CONFIG rd32i-base ROM arty-a7-rom)
doom_cpu_add_fpga_rom(arty-a7-rd32imd-rom uart-echo-rd32imd rd32imd-arty)
doom_cpu_add_simulation(
    arty-a7-rd32imd-sim
    DESIGN arty_a7
    CONFIG rd32imd-arty
    ROM arty-a7-rd32imd-rom
)
doom_cpu_add_xc7_synthesis(
    arty-a7-rd32imd-synth
    DESIGN arty_a7
    CONFIG rd32imd-arty
    ROM arty-a7-rd32imd-rom
)
doom_cpu_add_fpga_rom(arty-a7-pixels-rom arty-pixels rd32imd-arty)
doom_cpu_add_xc7_synthesis(
    arty-a7-pixels-synth
    DESIGN arty_a7
    CONFIG rd32imd-arty
    ROM arty-a7-pixels-rom
)
doom_cpu_add_fpga_rom(arty-game-rom arty-game-boot rd32imd-arty-boot)
doom_cpu_add_fpga_rom(arty-flash-rom arty-flash-boot rd32imd-flash-boot)
doom_cpu_add_simulation(
    arty-flash-sim
    DESIGN cached_soc
    CONFIG console-flash-lcd
    APP sim/arty_game
    ROM arty-flash-rom
)
doom_cpu_add_fpga_rom(arty-flash-net-rom arty-flash-net-boot rd32imd-flash-net-boot)
doom_cpu_add_simulation(
    arty-flash-net-sim
    DESIGN cached_soc
    CONFIG console-flash-net
    APP sim/arty_game
    ROM arty-flash-net-rom
)
doom_cpu_add_simulation(
    arty-power-tft-sim
    DESIGN cached_soc
    CONFIG console-power-tft
    APP sim/arty_game
    ROM arty-flash-rom
)
doom_cpu_add_simulation(
    arty-storage-tft-sim
    DESIGN cached_soc
    CONFIG console-storage-tft
    APP sim/arty_game
    ROM arty-flash-rom
)
foreach(variant IN ITEMS stream stream-tft)
    doom_cpu_add_simulation(
        arty-flash-${variant}-sim
        DESIGN cached_soc
        CONFIG console-flash-${variant}
        APP sim/arty_game
        ROM arty-flash-rom
    )
endforeach()
doom_cpu_add_simulation(arty-cache-sim DESIGN line_cache CONFIG default)
doom_cpu_add_simulation(arty-graphics-sim DESIGN cached_graphics CONFIG default)
doom_cpu_add_simulation(arty-graphics-lcd-sim DESIGN cached_graphics CONFIG lcd)
doom_cpu_add_simulation(
    arty-lcd-game-sim
    DESIGN cached_soc
    CONFIG lcd
    APP sim/arty_game
    ROM arty-game-rom
)
doom_cpu_add_simulation(
    arty-game-boot-sim
    DESIGN cached_soc
    CONFIG boot
    APP sim/arty_game
    ROM arty-game-rom
)
doom_cpu_add_simulation(mii-mac-sim DESIGN mii_mac CONFIG default)
doom_cpu_add_simulation(mii-mac-stream-sim DESIGN mii_mac CONFIG stream)
doom_cpu_add_simulation(indexed-scanout-sim DESIGN indexed_scanout CONFIG default)
doom_cpu_add_simulation(tft-scanout-sim DESIGN tft_scanout CONFIG default)
foreach(
    config
    IN
    ITEMS console console-lcd console-shallow-lcd console-net console-stream console-stream-tft
)
    doom_cpu_add_simulation(
        arty-${config}-sim
        DESIGN cached_soc
        CONFIG ${config}
        APP sim/arty_game
        ROM arty-game-rom
    )
endforeach()
doom_cpu_add_simulation(
    arty-game-sim
    DESIGN cached_soc
    CONFIG game
    APP sim/arty_game
    ROM arty-game-rom
)
doom_cpu_add_simulation(
    arty-game-small-sim
    DESIGN cached_soc
    CONFIG small
    APP sim/arty_game
    ROM arty-game-rom
)
# Only the storage TFT has a qualified fractional CPU clock.
if(CACHED_STORAGE_ONLY)
    set(storage_mapping ABC9_WIRE_PS 850)
    set(storage_seed 6)
else()
    set(storage_seed 7)
endif()
function(arty_cached_synthesis name config rom)
    if(CACHED_STORAGE_ONLY AND NOT config STREQUAL "storage-tft")
        foreach(target IN ITEMS arty-${name}-synth arty-a7-100t-${name})
            add_custom_target(
                ${target}
                COMMAND
                    "${CMAKE_COMMAND}" -E echo
                    "Only storage-tft supports ${CACHED_CPU_MHZ} MHz. Use the default clock for ${name}."
                COMMAND "${CMAKE_COMMAND}" -E false
                VERBATIM
            )
        endforeach()
        return()
    endif()
    doom_cpu_add_xc7_synthesis(
        arty-${name}-synth
        DESIGN arty_a7_game
        CONFIG ${config}
        ROM ${rom}
        ABC9
        ${storage_mapping}
        PARTITIONS cached_graphics xc7_ddr3 ${ARGN}
    )
    add_dependencies(arty-${name}-synth uberddr3)
endfunction()
arty_cached_synthesis(game default arty-game-rom)
arty_cached_synthesis(lcd lcd arty-game-rom)
arty_cached_synthesis(console console arty-game-rom)
arty_cached_synthesis(console-net console-net arty-game-rom)
arty_cached_synthesis(console-lcd console-lcd arty-game-rom)
arty_cached_synthesis(flash flash arty-flash-rom)
arty_cached_synthesis(flash-net flash-net arty-flash-net-rom)
arty_cached_synthesis(stream stream arty-flash-rom)
arty_cached_synthesis(stream-tft stream-tft arty-flash-rom)
# Keep the metering logic out of the CPU's ABC9 mapping pass.
arty_cached_synthesis(power-tft power-tft arty-flash-rom risc_doom_core)
arty_cached_synthesis(storage-tft storage-tft arty-flash-rom risc_doom_core)
doom_cpu_add_fpga_rom(arty-a7-tp1-rom arty-tp1 rd32imd-arty-tp1)
doom_cpu_add_simulation(arty-a7-tp1-sim DESIGN arty_a7 CONFIG rd32imd-arty-tp1 ROM arty-a7-tp1-rom)
doom_cpu_add_xc7_synthesis(
    arty-a7-tp1-synth
    DESIGN arty_a7
    CONFIG rd32imd-arty-tp1
    ROM arty-a7-tp1-rom
)
doom_cpu_add_simulation(ddr3-bench-sim DESIGN ddr3_bench CONFIG small)
doom_cpu_add_simulation(ddr3-console-sim DESIGN ddr3_console CONFIG fast)
doom_cpu_add_xc7_synthesis(arty-a7-ddr3-synth DESIGN arty_a7_ddr3 CONFIG default ABC9)
add_dependencies(arty-a7-ddr3-synth uberddr3)
block()
    set(board xc7a100tcsg324-1 cmake/platforms/arty-a7/arty-a7-100t.xdc)
    set(router_options CRITICALITY_EXPONENT 4 ALT_ROUTER_WEIGHTS)
    set(placement TIMING_WEIGHT 40 ${router_options})
    set(ddr_mhz 83.333333)
    set(ddr_xdc cmake/platforms/arty-a7/arty-a7-100t-ddr3.xdc)
    set(ddr_verify cmake/platforms/arty-a7/verify_ddr3.py)
    set(game_clocks clk=${ddr_mhz} cpu_clk=${CACHED_CPU_MHZ} gfx_clk=${CACHED_GFX_MHZ})
    doom_cpu_add_xc7_bitstream(arty-a7-100t-lights arty-a7-lights-synth ${board} 100)
    doom_cpu_add_xc7_bitstream(arty-a7-100t arty-a7-synth ${board} ${ARTY_A7_CLOCK_MHZ})
    doom_cpu_add_xc7_bitstream(
        arty-a7-100t-rd32imd
        arty-a7-rd32imd-synth
        ${board}
        ${ARTY_A7_RD32IMD_CLOCK_MHZ}
        SEED 8
        ${placement}
    )
    doom_cpu_add_xc7_bitstream(
        arty-a7-100t-pixels
        arty-a7-pixels-synth
        ${board}
        ${ARTY_A7_RD32IMD_CLOCK_MHZ}
        SEED 9
        ${placement}
    )
    doom_cpu_add_xc7_bitstream(
        arty-a7-100t-tp1
        arty-a7-tp1-synth
        ${board}
        ${ARTY_A7_CLOCK_MHZ}
        SEED 9
        ${placement}
    )
    function(arty_cached_bitstream name seed)
        if(CACHED_STORAGE_ONLY AND NOT name STREQUAL "storage-tft")
            return()
        endif()
        cmake_parse_arguments(PARSE_ARGV 2 profile "RIPUP" "CONFIGURE_PADS" "")
        if(profile_CONFIGURE_PADS)
            set(pads CONFIGURE_PADS "${profile_CONFIGURE_PADS}")
        endif()
        if(profile_RIPUP)
            set(placement TIMING_WEIGHT 30 ${router_options} TIMING_RIPUP)
        endif()
        doom_cpu_add_xc7_bitstream(
            arty-a7-100t-${name}
            arty-${name}-synth
            ${board}
            ${ddr_mhz}
            CLOCKS ${game_clocks}
            EXTRA_XDC ${ddr_xdc} ${profile_UNPARSED_ARGUMENTS}
            VERIFY_IO ${ddr_verify}
            SEED ${seed}
            ${placement}
            ${pads}
        )
    endfunction()
    set(lcd_xdc cmake/platforms/arty-a7/arty-a7-100t-lcd.xdc)
    set(console_xdc cmake/platforms/arty-a7/arty-a7-100t-console.xdc)
    arty_cached_bitstream(game 4)
    arty_cached_bitstream(lcd 3 RIPUP ${lcd_xdc} cmake/platforms/arty-a7/arty-a7-100t-replay.xdc)
    arty_cached_bitstream(console 4 ${console_xdc})
    set(net_xdc cmake/platforms/arty-a7/arty-a7-100t-net.xdc)
    set(flash_xdc cmake/platforms/arty-a7/arty-a7-100t-flash.xdc)
    block()
        list(APPEND game_clocks mii_rx=25 mii_tx=25)
        arty_cached_bitstream(console-net 2 ${console_xdc} ${net_xdc})
        arty_cached_bitstream(flash-net 2 ${console_xdc} ${net_xdc} ${flash_xdc})
        arty_cached_bitstream(stream 6 RIPUP ${console_xdc} ${net_xdc} ${flash_xdc} ${lcd_xdc})
        arty_cached_bitstream(
            stream-tft
            6
            RIPUP
            ${console_xdc}
            ${net_xdc}
            ${flash_xdc}
            cmake/platforms/arty-a7/arty-a7-100t-tft.xdc
        )
        arty_cached_bitstream(
            storage-tft
            ${storage_seed}
            RIPUP
            CONFIGURE_PADS cmake/platforms/arty-a7/xadc_pads.py
            ${console_xdc}
            ${net_xdc}
            ${flash_xdc}
            cmake/platforms/arty-a7/arty-a7-100t-tft.xdc
            cmake/platforms/arty-a7/arty-a7-100t-sd.xdc
        )
        arty_cached_bitstream(
            power-tft
            2
            RIPUP
            CONFIGURE_PADS cmake/platforms/arty-a7/xadc_pads.py
            ${console_xdc}
            ${net_xdc}
            ${flash_xdc}
            cmake/platforms/arty-a7/arty-a7-100t-tft.xdc
        )
    endblock()
    arty_cached_bitstream(console-lcd 3 ${console_xdc} ${lcd_xdc})
    arty_cached_bitstream(flash 6 RIPUP ${console_xdc} ${lcd_xdc} ${flash_xdc})
    doom_cpu_add_xc7_bitstream(
        arty-a7-100t-ddr3
        arty-a7-ddr3-synth
        ${board}
        ${ddr_mhz}
        EXTRA_XDC ${ddr_xdc}
        VERIFY_IO ${ddr_verify}
        SEED 3
    )
endblock()

include(firmware/examples/doomgeneric/Wad.cmake)
add_subdirectory(firmware/examples/doomgeneric)
include(sim/doom-index-bench/Launch.cmake)
include(tests/firmware/IndexBenchmark.cmake)
if(BUILD_TESTING)
    include(tests/firmware/Images.cmake)
    include(cmake/designs/ArtyResetTest.cmake)
    doom_cpu_add_simulation(
        arty-reset-sim
        DESIGN arty_reset_test
        CONFIG default
        APP tests/rtl/arty_reset
        ROM arty-game-rom
    )
endif()

doom_cpu_add_simulation(spi-sim DESIGN spi CONFIG default)
doom_cpu_add_simulation(sd-spi-sim DESIGN sd_spi CONFIG default)
doom_cpu_add_simulation(flash-reader-sim DESIGN flash_reader CONFIG default)
doom_cpu_add_simulation(tx-dma-sim DESIGN tx_dma CONFIG default)
doom_cpu_add_simulation(tx-mmio-arbiter-sim DESIGN tx_mmio_arbiter CONFIG default)
doom_cpu_add_simulation(tx-mmio-arbiter-next-cycle-sim DESIGN tx_mmio_arbiter CONFIG next-cycle)
doom_cpu_add_simulation(uart-sim DESIGN uart CONFIG default)
doom_cpu_add_simulation(uart-buffered-sim DESIGN uart CONFIG buffered)
doom_cpu_add_simulation(uart-batched-sim DESIGN uart CONFIG batched)
doom_cpu_add_simulation(uart-duplex-sim DESIGN uart CONFIG duplex)
doom_cpu_add_simulation(irq-timer-sim DESIGN irq_timer CONFIG default)
doom_cpu_add_simulation(input-levels-sim DESIGN input_levels CONFIG default)
doom_cpu_add_simulation(pong-sim DESIGN pong CONFIG default)
add_custom_target(pong)
add_dependencies(pong pong-sim)

include(cmake/platforms/Nangate45.cmake)
include(cmake/flows/OpenRoadHandoff.cmake)
doom_cpu_nangate45()
doom_cpu_add_synthesis(pong-nangate45-synth DESIGN pong CONFIG default PLATFORM nangate45)
set(nangate45_source_args "")
if(DOOM_CPU_NANGATE45_SOURCE_DIR)
    set(nangate45_source_args FALLBACK_SOURCE_DIR "${DOOM_CPU_NANGATE45_SOURCE_DIR}")
endif()
doom_cpu_add_platform(
    colormap45
    cmake/platforms/nangate45/colormap-assets.cmake
    ${nangate45_source_args}
)
doom_cpu_bind_memory_macro(
    nangate45
    texel_colormap_bank
    MAP "${CMAKE_CURRENT_SOURCE_DIR}/cmake/platforms/nangate45/colormap-bank.v"
    LIBERTY "${DOOM_CPU_COLORMAP45_MACRO_LIB}"
    LEF "${DOOM_CPU_COLORMAP45_MACRO_LEF}"
)
doom_cpu_add_synthesis(
    texel-colormap-cache-nangate45-synth
    DESIGN texel_colormap_cache
    CONFIG default
    PLATFORM nangate45
)
doom_cpu_add_synthesis(
    texel-pipeline-v1-nangate45-synth
    DESIGN texel_pipeline_v1
    CONFIG default
    PLATFORM nangate45
)
doom_cpu_add_synthesis(
    texel-pipeline-nangate45-synth
    DESIGN texel_pipeline
    CONFIG default
    PLATFORM nangate45
)

include(cmake/flows/Physical.cmake)
doom_cpu_add_physical(
    pong-nangate45
    SYNTHESIS pong-nangate45-synth
    SETTINGS "${PROJECT_SOURCE_DIR}/cmake/designs/pong-physical.cmake"
)

doom_cpu_add_synthesis(
    risc-doom-core-nangate45-synth
    DESIGN risc_doom_core
    CONFIG default
    PLATFORM nangate45
)
doom_cpu_add_synthesis(
    risc-doom-core-rd32im-nangate45-synth
    DESIGN risc_doom_core
    CONFIG rd32im
    PLATFORM nangate45
)
doom_cpu_add_synthesis(
    risc-doom-core-rd32imd-nangate45-synth
    DESIGN risc_doom_core
    CONFIG rd32imd
    PLATFORM nangate45
)
doom_cpu_add_physical(
    risc-doom-core-nangate45
    SYNTHESIS risc-doom-core-nangate45-synth
    SETTINGS "${PROJECT_SOURCE_DIR}/cmake/designs/risc-doom-core-physical.cmake"
)
doom_cpu_add_physical(
    risc-doom-core-rd32im-nangate45
    SYNTHESIS risc-doom-core-rd32im-nangate45-synth
    SETTINGS "${PROJECT_SOURCE_DIR}/cmake/designs/risc-doom-core-physical.cmake"
)

doom_cpu_add_platform(
    sram45
    cmake/platforms/nangate45/characterization-assets.cmake
    ${nangate45_source_args}
)

doom_cpu_add_simulation(instruction-cache-sim DESIGN instruction_cache CONFIG four-lines)
doom_cpu_add_platform(cache45 cmake/platforms/nangate45/cache-assets.cmake ${nangate45_source_args})
doom_cpu_bind_memory_macro(
    nangate45
    instruction_cache_bank
    MAP "${CMAKE_CURRENT_SOURCE_DIR}/cmake/platforms/nangate45/cache-bank.v"
    LIBERTY "${DOOM_CPU_CACHE45_MACRO_LIB}"
    LEF "${DOOM_CPU_CACHE45_MACRO_LEF}"
)
set(cache_target risc-doom-core-rd32im-icache-nangate45)
doom_cpu_add_synthesis(
    ${cache_target}-synth
    DESIGN risc_doom_core
    CONFIG rd32im-icache
    PLATFORM nangate45
)
include(cmake/flows/Ecp5.cmake)
doom_cpu_add_platform(logic-estimate cmake/platforms/logic-estimate/synth.ys ESTIMATE_ONLY)
function(cached_memory_checks config rom)
    set_property(GLOBAL APPEND PROPERTY DOOM_CPU_CACHED_ESTIMATES "${config}")
    doom_cpu_add_synthesis_estimate(
        arty-${config}-logic-estimate
        DESIGN cached_soc
        CONFIG ${config}
        PLATFORM logic-estimate
        ROM ${rom}
        HIERARCHY
    )
    doom_cpu_add_ecp5_map(arty-${config}-ecp5-map DESIGN cached_soc CONFIG ${config} ROM ${rom})
endfunction()
cached_memory_checks(boot arty-game-rom)
cached_memory_checks(lcd-boot arty-game-rom)
cached_memory_checks(console-flash-stream arty-flash-rom)
cached_memory_checks(console-flash-stream-tft arty-flash-rom)

doom_cpu_add_platform(xc7-estimate cmake/platforms/xc7-estimate/synth.ys ESTIMATE_ONLY)
doom_cpu_add_synthesis_estimate(
    texel-pipeline-v1-xc7-estimate-synth
    DESIGN texel_pipeline_v1
    CONFIG default
    PLATFORM xc7-estimate
)
doom_cpu_add_synthesis_estimate(
    texel-pipeline-xc7-estimate-synth
    DESIGN texel_pipeline
    CONFIG default
    PLATFORM xc7-estimate
)
doom_cpu_add_synthesis_estimate(
    risc-doom-core-rd32imd-xc7-estimate-synth
    DESIGN risc_doom_core
    CONFIG rd32imd
    PLATFORM xc7-estimate
)
foreach(ladder IN LISTS ladders)
    get_property(rungs GLOBAL PROPERTY "DOOM_CPU_CORE_LADDERS.${ladder}.RUNGS")
    foreach(rung IN LISTS rungs)
        doom_cpu_add_synthesis(
            risc-doom-core-${rung}-nangate45-synth
            DESIGN risc_doom_core
            CONFIG ${rung}
            PLATFORM nangate45
        )
        doom_cpu_add_synthesis_estimate(
            risc-doom-core-${rung}-xc7-estimate-synth
            DESIGN risc_doom_core
            CONFIG ${rung}
            PLATFORM xc7-estimate
        )
    endforeach()
endforeach()
set(video_cores rd32i-history-0-base rd32im-history-0-base rd32imd-history-0-base rd32imd)
foreach(config IN ITEMS rd32i-history-0-base rd32im-history-0-base)
    doom_cpu_add_synthesis(
        risc-doom-core-${config}-nangate45-synth
        DESIGN risc_doom_core
        CONFIG ${config}
        PLATFORM nangate45
    )
endforeach()
foreach(config IN ITEMS rd32i ${video_cores})
    if(config STREQUAL "rd32i")
        set(core_synthesis risc-doom-core-nangate45-synth)
    else()
        set(core_synthesis risc-doom-core-${config}-nangate45-synth)
    endif()
    doom_cpu_add_physical(
        risc-doom-core-${config}-nangate45-characterization
        SYNTHESIS ${core_synthesis}
        SETTINGS "${PROJECT_SOURCE_DIR}/cmake/designs/risc-doom-core-characterization.cmake"
    )
    add_dependencies(risc-doom-core-${config}-nangate45-characterization sram45_platform)
endforeach()

include(tests/firmware/MicroarchSweep.cmake)
doom_cpu_add_microarch_sweep(
    history
    doom-index-uncompressed-rd32imd
    benchmark-doom-index-rd32imd
    TABLE_SHA256 1665026ec9eb1aec026ec1bf8b6e3d0abb8101614dc45e78129855c509343d8c
)
doom_cpu_add_microarch_sweep(
    history
    doom-index-uncompressed-rd32imd-tp
    benchmark-doom-index-rd32imd-tp
    VARIANT tp
    VARIANT_SYNTHESIS texel-pipeline-nangate45-synth
    TABLE_SHA256 64ce64cef0765f4923fc05b9426e05f00444ecaf8268bf28e5feb9e7c32245a1
)

doom_cpu_add_physical(
    ${cache_target}
    SYNTHESIS ${cache_target}-synth
    SETTINGS "${CMAKE_CURRENT_SOURCE_DIR}/cmake/designs/risc-doom-cache-physical.cmake"
)

doom_cpu_add_platform(
    data45
    cmake/platforms/nangate45/data-sram-assets.cmake
    ${nangate45_source_args}
)
doom_cpu_bind_memory_macro(
    nangate45
    sram
    MAP "${CMAKE_CURRENT_SOURCE_DIR}/cmake/platforms/nangate45/sram-bank.v"
    LIBERTY "${DOOM_CPU_DATA45_MACRO_LIB}"
    LEF "${DOOM_CPU_DATA45_MACRO_LEF}"
)
doom_cpu_add_platform(
    io45
    "${CMAKE_CURRENT_SOURCE_DIR}/cmake/platforms/nangate45/io-assets.cmake"
    FALLBACK_SOURCE_DIR "${CMAKE_CURRENT_SOURCE_DIR}/cmake/platforms/nangate45/io"
)
doom_cpu_bind_pad_cells(
    nangate45
    chip_pads
    MAP "${CMAKE_CURRENT_SOURCE_DIR}/cmake/platforms/nangate45/io-pads.v"
    LIBERTY "${DOOM_CPU_IO45_PAD_LIB}"
    LEF "${DOOM_CPU_IO45_PAD_LEF}"
)
set(video_comparison_chips
    rd32i-rev1-chip
    rd32im-unoptimized-chip
    rd32imd-unoptimized-chip
    rd32imd-optimized-chip
)
foreach(config IN LISTS video_comparison_chips)
    doom_cpu_add_synthesis(
        ${config}-nangate45-synth
        DESIGN risc_doom_chip
        CONFIG ${config}
        PLATFORM nangate45
    )
    doom_cpu_add_physical(
        ${config}-nangate45
        SYNTHESIS ${config}-nangate45-synth
        SETTINGS "${PROJECT_SOURCE_DIR}/cmake/designs/rd32i-rev1-chip-physical.cmake"
        VERIFY "${PROJECT_SOURCE_DIR}/cmake/designs/chip-verify.tcl"
    )
endforeach()

doom_cpu_add_synthesis(
    rd32imd-tp1-chip-nangate45-synth
    DESIGN risc_doom_chip
    CONFIG rd32imd-tp1-chip
    PLATFORM nangate45
)
doom_cpu_add_chip_plan(
    rd32imd-tp1-chip-nangate45-plan
    SYNTHESIS rd32imd-tp1-chip-nangate45-synth
    SPEC "${PROJECT_SOURCE_DIR}/cmake/designs/rd32imd-tp1-chip.json"
)
doom_cpu_add_physical(
    rd32imd-tp1-chip-nangate45
    SYNTHESIS rd32imd-tp1-chip-nangate45-synth
    SETTINGS "${PROJECT_SOURCE_DIR}/cmake/designs/rd32imd-tp1-chip-physical.cmake"
    VERIFY "${PROJECT_SOURCE_DIR}/cmake/designs/chip-verify.tcl"
)

# A source package can omit the film, activity and viewer tools.
set(media_default ON)
foreach(component IN ITEMS activity viewer film)
    if(NOT IS_DIRECTORY "${PROJECT_SOURCE_DIR}/tools/${component}")
        set(media_default OFF)
    endif()
endforeach()
option(DOOM_CPU_MEDIA "Build viewer and film targets and register their tests" ${media_default})
if(DOOM_CPU_MEDIA)
    include(cmake/flows/CircuitActivity.cmake)
endif()

if(BUILD_TESTING)
    include(tests/Project.cmake)
endif()
