include_guard(GLOBAL)
doom_cpu_add_rtl_block(
    NAME arty_cache
    SOURCES "../../rtl/memory/arty_cache_bank.v" "../../rtl/memory/arty_cache.v"
)
doom_cpu_add_design(
    NAME arty_cache
    ROOT arty_cache
    TOP arty_cache
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/arty_cache"
)
doom_cpu_add_design_config(DESIGN arty_cache NAME default)
