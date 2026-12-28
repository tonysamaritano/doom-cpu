include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/AsyncFifo.cmake")
doom_cpu_add_rtl_block(NAME arty_cache_tags SOURCES "../../rtl/memory/line_cache_tags.v")
doom_cpu_add_memory_macro(line_cache_tags BLOCK arty_cache_tags)
doom_cpu_add_rtl_block(NAME arty_cache_lane SOURCES "../../rtl/memory/line_cache_lane.v")
doom_cpu_add_memory_macro(line_cache_lane BLOCK arty_cache_lane)
doom_cpu_add_rtl_block(
    NAME arty_cache
    SOURCES
        "../../rtl/memory/line_cache_bank.v"
        "../../rtl/memory/line_cache_bridge.v"
        "../../rtl/memory/line_cache.v"
    DEPENDS async_fifo arty_cache_tags arty_cache_lane
)
doom_cpu_add_design(
    NAME arty_cache
    ROOT arty_cache
    TOP line_cache
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/arty_cache"
)
doom_cpu_add_design_config(DESIGN arty_cache NAME default)
