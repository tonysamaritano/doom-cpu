include_guard(GLOBAL)
include("${CMAKE_CURRENT_LIST_DIR}/TexelPipelineRegisters.cmake")

function(doom_cpu_generate_texel_pipeline_v1_registers output)
    set(c_header
        "/* Generated TP1 register and descriptor definitions. */\n#ifndef TEXEL_PIPELINE_V1_REGS_H\n#define TEXEL_PIPELINE_V1_REGS_H\n"
    )
    set(rtl_header
        "// Generated TP1 register and descriptor definitions.\n`ifndef TEXEL_PIPELINE_V1_REGS_VH\n`define TEXEL_PIPELINE_V1_REGS_VH\n"
    )
    doom_cpu_texel_legacy_fields()
    set(registers
        ${legacy_registers}
        PLANE_GO=20
        WALL_CONTEXT_BEGIN=24
        WALL_CONTEXT_DATA=28
        WALL_GEOMETRY=2c
        WALL_SCALE=30
        WALL_GO=34
        CONTROL=38
    )
    foreach(register IN LISTS registers)
        string(REPLACE "=" ";" fields "${register}")
        list(GET fields 0 name)
        list(GET fields 1 offset)
        string(APPEND c_header "#define TEXEL_PIPELINE_V1_REG_${name} 0x${offset}u\n")
        string(APPEND rtl_header "`define TEXEL_PIPELINE_V1_REG_${name} 6'h${offset}\n")
    endforeach()
    set(status)
    foreach(pair IN LISTS legacy_status)
        string(REPLACE "=" ";" fields "${pair}")
        list(GET fields 0 name)
        list(GET fields 1 hex)
        math(EXPR value "0x${hex}")
        list(APPEND status "STATUS_${name}=${value}")
    endforeach()
    foreach(
        field
        IN
        ITEMS
            ${status}
            CONTROL_ROW_CACHE_CLEAR=1
            SETUP_QUEUE_DEPTH=8
            ${legacy_geometry}
            WIDTH=320
            HEIGHT=200
            WALL_X_SHIFT=0
            WALL_YLO_SHIFT=9
            WALL_YHI_SHIFT=17
            WALL_TIER_SHIFT=25
            WALL_RESIDENT_SHIFT=27
            WALL_DIRECTORY_BITS_SHIFT=28
            WALL_TIER_SOLID=1
            WALL_TIER_UPPER=2
            WALL_TIER_LOWER=3
            PLANE_FRAMEBUFFER=0
            PLANE_SOURCE=1
            PLANE_TOP=2
            PLANE_BOTTOM=3
            PLANE_RANGE=4
            PLANE_HEIGHT=5
            PLANE_VIEWX=6
            PLANE_VIEWY=7
            PLANE_VIEWANGLE=8
            PLANE_BASEXSCALE=9
            PLANE_BASEYSCALE=10
            PLANE_YSLOPE=11
            PLANE_DISTSCALE=12
            PLANE_XTOVIEWANGLE=13
            PLANE_FINESINE=14
            PLANE_LIGHT=15
            PLANE_WORDS=16
            PLANE_MINX_SHIFT=0
            PLANE_MAXX_SHIFT=9
            PLANE_FIXED_LIGHT=1
            WALL_FRAMEBUFFER=0
            WALL_CENTERY=1
            WALL_XTOVIEWANGLE=2
            WALL_FINETANGENT=3
            WALL_OFFSET=4
            WALL_DISTANCE=5
            WALL_CENTERANGLE=6
            WALL_LIGHTS=7
            WALL_MIDTEXTUREMID=8
            WALL_TOPTEXTUREMID=9
            WALL_BOTTOMTEXTUREMID=10
            WALL_CONTEXT_WORDS=11
    )
        string(REPLACE "=" ";" fields "${field}")
        list(GET fields 0 name)
        list(GET fields 1 value)
        string(APPEND c_header "#define TEXEL_PIPELINE_V1_${name} ${value}u\n")
        string(APPEND rtl_header "`define TEXEL_PIPELINE_V1_${name} ${value}\n")
    endforeach()
    string(APPEND c_header "#endif\n")
    string(APPEND rtl_header "`endif\n")
    file(CONFIGURE OUTPUT "${output}/texel_pipeline_v1_regs.h" CONTENT "@c_header@" @ONLY)
    file(CONFIGURE OUTPUT "${output}/texel_pipeline_v1_regs.vh" CONTENT "@rtl_header@" @ONLY)
endfunction()
