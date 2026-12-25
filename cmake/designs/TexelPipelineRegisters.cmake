include_guard(GLOBAL)

# Shared by the 5-bit TP0 and 6-bit TP1 register windows.
function(doom_cpu_texel_legacy_fields)
    set(legacy_registers
        DEST=00
        COUNT=04
        POS=08
        STEP=0c
        SOURCE=10
        SPAN_GO=14
        COLUMN_GO=18
        STATUS=1c
        PARENT_SCOPE
    )
    set(legacy_status BUSY=01 QUEUE_LEVEL_MASK=1e QUEUE_LEVEL_SHIFT=01 ERROR=100 PARENT_SCOPE)
    set(legacy_geometry STRIDE=320 SPAN_TILE_BITS=6 COLUMN_WRAP_BITS=7 PARENT_SCOPE)
endfunction()

function(doom_cpu_generate_texel_pipeline_registers output)
    doom_cpu_texel_legacy_fields()
    set(c_header
        "/* Generated texel pipeline register definitions. */\n#ifndef TEXEL_PIPELINE_REGS_H\n#define TEXEL_PIPELINE_REGS_H\n"
    )
    set(rtl_header
        "// Generated texel pipeline register definitions.\n`ifndef TEXEL_PIPELINE_REGS_VH\n`define TEXEL_PIPELINE_REGS_VH\n"
    )
    foreach(register IN LISTS legacy_registers)
        string(REPLACE "=" ";" fields "${register}")
        list(GET fields 0 name)
        list(GET fields 1 offset)
        string(APPEND c_header "#define TEXEL_PIPELINE_REG_${name} 0x${offset}u\n")
        string(APPEND rtl_header "`define TEXEL_PIPELINE_REG_${name} 5'h${offset}\n")
    endforeach()
    foreach(field IN LISTS legacy_status)
        string(REPLACE "=" ";" fields "${field}")
        list(GET fields 0 name)
        list(GET fields 1 value)
        string(APPEND c_header "#define TEXEL_PIPELINE_STATUS_${name} 0x${value}u\n")
        string(APPEND rtl_header "`define TEXEL_PIPELINE_STATUS_${name} 32'h${value}\n")
    endforeach()
    # The SoC instantiates the default texture geometry. Firmware and the
    # functional interpreter read the same values.
    foreach(field IN LISTS legacy_geometry)
        string(REPLACE "=" ";" fields "${field}")
        list(GET fields 0 name)
        list(GET fields 1 value)
        string(APPEND c_header "#define TEXEL_PIPELINE_${name} ${value}u\n")
        string(APPEND rtl_header "`define TEXEL_PIPELINE_${name} ${value}\n")
    endforeach()
    string(APPEND c_header "#endif\n")
    string(APPEND rtl_header "`endif\n")
    file(CONFIGURE OUTPUT "${output}/texel_pipeline_regs.h" CONTENT "@c_header@" @ONLY)
    file(CONFIGURE OUTPUT "${output}/texel_pipeline_regs.vh" CONTENT "@rtl_header@" @ONLY)
endfunction()
