include_guard(GLOBAL)
doom_cpu_add_rtl_block(
    NAME texel_colormap_bank
    SOURCES "../../rtl/peripherals/texel/texel_colormap_bank.v"
)
doom_cpu_add_memory_macro(texel_colormap_bank BLOCK texel_colormap_bank)
doom_cpu_add_rtl_block(
    NAME texel_colormap_cache
    DEPENDS texel_colormap_bank
    SOURCES "../../rtl/peripherals/texel/texel_colormap_cache.v"
)
doom_cpu_add_design(
    NAME texel_colormap_cache
    ROOT texel_colormap_cache
    TOP texel_colormap_cache
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/texel_colormap_cache"
)
doom_cpu_add_design_config(DESIGN texel_colormap_cache NAME default)
