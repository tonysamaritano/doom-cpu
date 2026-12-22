cmake_minimum_required(VERSION 3.28)

set(source "${WORK}/source")
file(MAKE_DIRECTORY "${source}")
file(
    WRITE "${source}/CMakeLists.txt"
    [=[
cmake_minimum_required(VERSION 3.28)
project(interpreter_profiles LANGUAGES CXX)
include("${REPO}/cmake/Design.cmake")
include("${REPO}/cmake/designs/RiscDoomSoc.cmake")
doom_cpu_add_core_profile(spot-only EXTENSIONS dspot)
doom_cpu_add_core_extension(unknown MATTR unknown DEFINE SOC_UNKNOWN_FEATURE BLOCKS instruction_cache)
doom_cpu_add_core_profile(unknown-core EXTENSIONS unknown)
doom_cpu_add_core_profile(other-reset PARAMETERS RESET_PC=256)
doom_cpu_add_core_profile(slow-core MICROARCH fetch=serial data_outstanding=1)
doom_cpu_add_soc_config(slow-board CORE slow-core ROM_REGION rom0 MEMORIES rom0)
doom_cpu_add_soc_config(extra-rtl-board CORE rd32i ROM_REGION rom0 MEMORIES rom0)
set_property(GLOBAL APPEND PROPERTY "DOOM_CPU_DESIGN.risc_doom_soc.CONFIG.extra-rtl-board.DEFINES" SOC_UNKNOWN_DEFINE)
doom_cpu_add_soc_config(other-reset-board CORE other-reset ROM_REGION rom0 MEMORIES rom0)
doom_cpu_add_soc_config(unknown-board CORE unknown-core ROM_REGION rom0 MEMORIES rom0)
doom_cpu_add_soc_config(spot-board CORE spot-only ROM_REGION rom0 MEMORIES rom0)
get_property(spot_march GLOBAL PROPERTY DOOM_CPU_SOC_CORE.spot-only.MARCH)
if(NOT spot_march STREQUAL "rd32i+dspot")
    message(FATAL_ERROR "Partial D core lost its C compiler architecture")
endif()
doom_cpu_add_soc_config(lab-board CORE rd32i ROM_REGION rom0 MEMORIES rom0)
doom_cpu_add_mmio_instance(tiny_ram sram 0x10000000 2 RTL_INSTANCE sram0)
doom_cpu_add_soc_config(tiny-ram CORE rd32i ROM_REGION rom0 MEMORIES rom0 tiny_ram)
doom_cpu_add_mmio_instance(full_rom external_rom 0 4294967296 RTL_INSTANCE rom0)
doom_cpu_add_soc_config(full-rom CORE rd32i ROM_REGION full_rom MEMORIES full_rom)
add_library(rd32-sim-io INTERFACE)
add_subdirectory("${REPO}/sim/interpreter" interpreter)
get_target_property(profiles rd32-interpreter DOOM_CPU_PROFILES)
if(NOT "lab-board" IN_LIST profiles)
    message(FATAL_ERROR "Interpreter must expose supported profiles by their declared name")
endif()
file(STRINGS "${CMAKE_BINARY_DIR}/interpreter/profiles.h" board_entry REGEX "lab-board")
file(STRINGS "${CMAKE_BINARY_DIR}/interpreter/profiles.h" spot_entry REGEX "spot-board")
if(NOT spot_entry MATCHES "flags[.]dspot = true" OR spot_entry MATCHES "flags[.](multiply|dfix|dlbux) = true")
    message(FATAL_ERROR "A spot-only profile must enable just the SPOT decoder")
endif()
if(NOT board_entry OR board_entry MATCHES "flags[.]multiply = true")
    message(FATAL_ERROR "Renamed RD32I profile must have M disabled")
endif()
if(NOT "rd32i-index-bench" IN_LIST profiles OR NOT "rd32im-index-bench" IN_LIST profiles
    OR NOT "rd32imd-index-bench" IN_LIST profiles)
    message(FATAL_ERROR "Interpreter must expose all indexed benchmark profiles")
endif()
if(NOT "rd32im-icache-base" IN_LIST profiles)
    message(FATAL_ERROR "Cache geometry must preserve interpreter support for the base machine")
endif()
if(NOT "slow-board" IN_LIST profiles)
    message(FATAL_ERROR "Microarchitecture selections must preserve interpreter support")
endif()
if("unknown-board" IN_LIST profiles OR "other-reset-board" IN_LIST profiles OR "extra-rtl-board" IN_LIST profiles)
    message(FATAL_ERROR "Interpreter advertised a profile with unsupported core options")
endif()
if("tiny-ram" IN_LIST profiles OR "full-rom" IN_LIST profiles)
    message(FATAL_ERROR "Interpreter advertised a profile whose memory windows it cannot represent")
endif()
]=]
)

set(configure
    "${CMAKE_COMMAND}"
    -G
    Ninja
    -S
    "${source}"
    "-DREPO=${REPO}"
    "-DCMAKE_CXX_COMPILER=${CXX}"
)
execute_process(COMMAND ${configure} -B "${WORK}/compatible" COMMAND_ERROR_IS_FATAL ANY)
