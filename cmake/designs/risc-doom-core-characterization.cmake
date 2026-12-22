include("${CMAKE_CURRENT_LIST_DIR}/risc-doom-core-physical.cmake")
set(constraints "${CMAKE_CURRENT_LIST_DIR}/risc-doom-core-characterization.sdc")
set(TOP core_sram_fixture)
set(fixture_source "${CMAKE_CURRENT_LIST_DIR}/../platforms/nangate45/core-sram-fixture.v")
set(macro_lib "${DOOM_CPU_SRAM45_MACRO_LIB}")
set(macro_lef "${DOOM_CPU_SRAM45_MACRO_LEF}")
set(macro_master fakeram45_512x64)
set(macro_placements "{instruction_sram 12 16} {data_sram 198 16}")
set(die_area "0 0 370 300")
set(core_area "5 5 365 295")
set(extraction_rules "${DOOM_CPU_SRAM45_RCX_RULES}")
set(DOOM_CPU_CORE_CHAR_PLACEMENT_SEED
    1
    CACHE STRING
    "Detailed-placement seed for core/SRAM characterization"
)
if(NOT DOOM_CPU_CORE_CHAR_PLACEMENT_SEED MATCHES "^[0-9]+$")
    message(FATAL_ERROR "The core characterization placement seed must be a nonnegative integer")
endif()
set(placement_seed "${DOOM_CPU_CORE_CHAR_PLACEMENT_SEED}")
