include_guard(GLOBAL)
doom_cpu_add_rtl_block(NAME dual_clock_ram SOURCES "../../rtl/memory/dual_clock_ram.v")
doom_cpu_add_memory_macro(dual_clock_ram BLOCK dual_clock_ram)
