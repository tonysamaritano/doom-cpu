include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/AsyncFifo.cmake")
doom_cpu_add_rtl_block(NAME arty_cache_tags SOURCES "../../rtl/memory/arty_cache_tags.v")
doom_cpu_add_memory_macro(arty_cache_tags BLOCK arty_cache_tags)
doom_cpu_add_rtl_block(NAME arty_cache_lane SOURCES "../../rtl/memory/arty_cache_lane.v")
doom_cpu_add_memory_macro(arty_cache_lane BLOCK arty_cache_lane)
doom_cpu_add_rtl_block(
    NAME arty_cache
    SOURCES
        "../../rtl/memory/arty_cache_bank.v"
        "../../rtl/memory/arty_cache_ddr.v"
        "../../rtl/memory/arty_cache.v"
    DEPENDS async_fifo arty_cache_tags arty_cache_lane
)
doom_cpu_add_design(
    NAME arty_cache
    ROOT arty_cache
    TOP arty_cache
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/arty_cache"
)
doom_cpu_add_design_config(DESIGN arty_cache NAME default)
