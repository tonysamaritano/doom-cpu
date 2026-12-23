include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/TexelPipeline.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/TexelPipelineV1Registers.cmake")

if(NOT CMAKE_SCRIPT_MODE_FILE)
    set(DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR "${PROJECT_BINARY_DIR}/targets/texel-pipeline-v1")
    doom_cpu_generate_texel_pipeline_v1_registers("${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}")
endif()
set(texel_pipeline_v1_headers "")
if(DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR)
    list(
        APPEND texel_pipeline_v1_headers
        HEADERS
        "${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}/texel_pipeline_v1_regs.vh"
        INCLUDE_DIRS
        "${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}"
    )
endif()

doom_cpu_add_rtl_block(
    NAME texel_pipeline_v1
    SOURCES
        "../../rtl/peripherals/texel/texel_pipeline_v1.v"
        "../../rtl/peripherals/texel/texel_pipeline_v1_access.v"
        "../../rtl/peripherals/texel/texel_setup.v"
        ${texel_pipeline_v1_headers}
    DEPENDS texel_pipeline
)
unset(texel_pipeline_v1_headers)
doom_cpu_add_design(
    NAME texel_pipeline_v1
    ROOT texel_pipeline_v1
    TOP texel_pipeline_v1
    HDL verilog-2005
    SIM_TESTS "../../tests/rtl/texel_pipeline_v1"
)
doom_cpu_add_design_config(DESIGN texel_pipeline_v1 NAME default)
