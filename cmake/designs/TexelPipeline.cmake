include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/TexelPipelineRegisters.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/TexelColormapCache.cmake")

set(DOOM_CPU_TEXEL_PIPELINE_REG_DIR "${PROJECT_BINARY_DIR}/targets/texel-pipeline")
doom_cpu_generate_texel_pipeline_registers("${DOOM_CPU_TEXEL_PIPELINE_REG_DIR}")

doom_cpu_add_rtl_block(NAME texel_pipeline
    SOURCES "../../rtl/peripherals/texel/texel_pipeline.v"
    HEADERS "${DOOM_CPU_TEXEL_PIPELINE_REG_DIR}/texel_pipeline_regs.vh"
    INCLUDE_DIRS "${DOOM_CPU_TEXEL_PIPELINE_REG_DIR}"
    DEPENDS texel_colormap_cache)
doom_cpu_add_design(NAME texel_pipeline ROOT texel_pipeline TOP texel_pipeline HDL verilog-2005
    SIM_TESTS "../../tests/rtl/texel_pipeline")
doom_cpu_add_design_config(DESIGN texel_pipeline NAME default)
