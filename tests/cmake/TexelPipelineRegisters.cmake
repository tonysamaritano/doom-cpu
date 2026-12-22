cmake_minimum_required(VERSION 3.28)

file(
    STRINGS "${REGISTERS}/texel_pipeline_regs.h"
    c_defines
    REGEX "^#define TEXEL_PIPELINE_(REG|STATUS)_"
)
file(
    STRINGS "${REGISTERS}/texel_pipeline_regs.vh"
    rtl_defines
    REGEX "^`define TEXEL_PIPELINE_(REG|STATUS)_"
)
list(TRANSFORM c_defines REPLACE "^#define TEXEL_PIPELINE_([^ ]+) 0x([0-9a-f]+)u$" "\\1=\\2")
list(TRANSFORM rtl_defines REPLACE "^`define TEXEL_PIPELINE_([^ ]+) (5|32)'h([0-9a-f]+)$" "\\1=\\3")
set(expected
    REG_DEST=00
    REG_COUNT=04
    REG_POS=08
    REG_STEP=0c
    REG_SOURCE=10
    REG_SPAN_GO=14
    REG_COLUMN_GO=18
    REG_STATUS=1c
    STATUS_BUSY=01
    STATUS_QUEUE_LEVEL_MASK=1e
    STATUS_QUEUE_LEVEL_SHIFT=01
    STATUS_ERROR=100
)
if(NOT c_defines STREQUAL expected OR NOT rtl_defines STREQUAL expected)
    message(
        FATAL_ERROR
        "Texel pipeline register ABI mismatch\nExpected: ${expected}\nC: ${c_defines}\nRTL: ${rtl_defines}"
    )
endif()

file(
    STRINGS "${REGISTERS}/texel_pipeline_regs.h"
    c_geometry
    REGEX "^#define TEXEL_PIPELINE_(STRIDE|SPAN_TILE_BITS|COLUMN_WRAP_BITS) "
)
file(
    STRINGS "${REGISTERS}/texel_pipeline_regs.vh"
    rtl_geometry
    REGEX "^`define TEXEL_PIPELINE_(STRIDE|SPAN_TILE_BITS|COLUMN_WRAP_BITS) "
)
list(TRANSFORM c_geometry REPLACE "^#define TEXEL_PIPELINE_([^ ]+) ([0-9]+)u$" "\\1=\\2")
list(TRANSFORM rtl_geometry REPLACE "^`define TEXEL_PIPELINE_([^ ]+) ([0-9]+)$" "\\1=\\2")
set(expected_geometry STRIDE=320 SPAN_TILE_BITS=6 COLUMN_WRAP_BITS=7)
if(NOT c_geometry STREQUAL expected_geometry OR NOT rtl_geometry STREQUAL expected_geometry)
    message(
        FATAL_ERROR
        "Texel pipeline geometry mismatch\nExpected: ${expected_geometry}\nC: ${c_geometry}\nRTL: ${rtl_geometry}"
    )
endif()
