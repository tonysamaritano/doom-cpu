include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/AsyncFifo.cmake")
doom_cpu_add_rtl_block(NAME line_cache_tags SOURCES "../../rtl/memory/line_cache_tags.v")
doom_cpu_add_memory_macro(line_cache_tags BLOCK line_cache_tags)
doom_cpu_add_rtl_block(NAME line_cache_lane SOURCES "../../rtl/memory/line_cache_lane.v")
doom_cpu_add_memory_macro(line_cache_lane BLOCK line_cache_lane)
doom_cpu_add_rtl_block(
    NAME line_cache
    SOURCES
        "../../rtl/memory/line_cache_bank.v"
        "../../rtl/memory/line_cache_bridge.v"
        "../../rtl/memory/line_cache.v"
    DEPENDS async_fifo line_cache_tags line_cache_lane
)
doom_cpu_add_design(
    NAME line_cache
    ROOT line_cache
    TOP line_cache
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/arty_cache"
)
doom_cpu_add_design_config(DESIGN line_cache NAME default)
