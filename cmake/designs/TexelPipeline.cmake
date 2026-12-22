include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/TexelPipelineRegisters.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/TexelColormapCache.cmake")

if(NOT CMAKE_SCRIPT_MODE_FILE)
    set(DOOM_CPU_TEXEL_PIPELINE_REG_DIR "${PROJECT_BINARY_DIR}/targets/texel-pipeline")
    doom_cpu_generate_texel_pipeline_registers("${DOOM_CPU_TEXEL_PIPELINE_REG_DIR}")
endif()
set(texel_pipeline_headers "")
if(DOOM_CPU_TEXEL_PIPELINE_REG_DIR)
    list(
        APPEND texel_pipeline_headers
        HEADERS
        "${DOOM_CPU_TEXEL_PIPELINE_REG_DIR}/texel_pipeline_regs.vh"
        INCLUDE_DIRS
        "${DOOM_CPU_TEXEL_PIPELINE_REG_DIR}"
    )
endif()

doom_cpu_add_rtl_block(
    NAME texel_pipeline
    SOURCES "../../rtl/peripherals/texel/texel_pipeline.v" ${texel_pipeline_headers}
    DEPENDS texel_colormap_cache
)
unset(texel_pipeline_headers)
doom_cpu_add_design(
    NAME texel_pipeline
    ROOT texel_pipeline
    TOP texel_pipeline
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/texel_pipeline"
)
doom_cpu_add_design_config(DESIGN texel_pipeline NAME default)
doom_cpu_add_design_config(DESIGN texel_pipeline NAME no-combine PARAMETERS COMBINE_SPANS=0)
