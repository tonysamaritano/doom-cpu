# Input addresses increase by byte. $readmemh expects one little-endian
# 32-bit word per line, including zero fill through the end of the window.
file(SIZE "${INPUT}" bytes)
math(EXPR alignment "${SIZE} % 4")
if(bytes EQUAL 0 OR bytes GREATER SIZE OR alignment)
    message(FATAL_ERROR "Invalid ${bytes}-byte image for ${SIZE}-byte word ROM")
endif()
file(READ "${INPUT}" image HEX)
math(EXPR fill "${SIZE} - ${bytes}")
string(REPEAT "00" ${fill} padding)
string(REGEX REPLACE "(..)(..)(..)(..)" "\\4\\3\\2\\1\n" words "${image}${padding}")
# A guest linker change can relink the loader without changing a boot word.
# Keep the timestamp in that case so synthesis and routing can reuse the FPGA.
file(CONFIGURE OUTPUT "${OUTPUT}" CONTENT "@words@" @ONLY)
