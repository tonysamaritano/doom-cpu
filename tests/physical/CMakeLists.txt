cmake_minimum_required(VERSION 3.28)
project(physical_recovery LANGUAGES NONE)

set(repository "${CMAKE_CURRENT_LIST_DIR}/../..")
include("${repository}/cmake/platforms/Platform.cmake")
include("${repository}/cmake/flows/Physical.cmake")

set(DOOM_CPU_DOWNLOAD_DIR "${PROJECT_BINARY_DIR}/downloads")
doom_cpu_add_platform(nangate45 "${FIXTURES}/assets.cmake")

# Start at the checked netlist boundary. OpenROAD runs against fixture data.
add_custom_target(fixture-synth)
set_target_properties(
    fixture-synth
    PROPERTIES
        DOOM_CPU_DESIGN fixture
        DOOM_CPU_CONFIG default
        DOOM_CPU_PLATFORM nangate45
        DOOM_CPU_TOP fixture
        DOOM_CPU_MAPPED_NETLIST "${FIXTURES}/mapped.v"
        DOOM_CPU_OPENROAD_LINK_REPORT "${FIXTURES}/link.log"
)
doom_cpu_add_physical(fixture-route SYNTHESIS fixture-synth SETTINGS "${FIXTURES}/settings.cmake")
doom_cpu_add_physical(
    fixture-timing
    SYNTHESIS fixture-synth
    SETTINGS "${FIXTURES}/timing-settings.cmake"
)
