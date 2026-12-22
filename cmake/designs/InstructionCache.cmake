include_guard(GLOBAL)
doom_cpu_add_rtl_block(NAME instruction_cache SOURCES "../../rtl/memory/instruction_cache.v")
doom_cpu_add_memory_macro(instruction_cache_bank BLOCK instruction_cache)
doom_cpu_add_design(
    NAME instruction_cache
    ROOT instruction_cache
    TOP instruction_cache
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/risc_doom/icache"
)
doom_cpu_add_design_config(DESIGN instruction_cache NAME four-lines PARAMETERS INDEX_BITS=2)
