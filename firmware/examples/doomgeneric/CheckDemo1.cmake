# Pin the complete stream of little-endian word digests independently of the
# guest. The three uncompressed checkpoints are compared byte by byte on USB.
cmake_minimum_required(VERSION 3.28)
file(READ "${CMAKE_CURRENT_LIST_DIR}/demo1-pins.json" pins)
set(files
    hashes.bin
    palettes.bin
    frame-1.idx
    frame-40.idx
    frame-5026.idx
)
foreach(file IN LISTS files)
    string(JSON expected GET "${pins}" native "${file}")
    file(SHA256 "pending/${file}" actual)
    if(NOT actual STREQUAL expected)
        message(FATAL_ERROR "Unexpected DEMO1 ${file} SHA-256 ${actual}, expected ${expected}")
    endif()
endforeach()
foreach(file IN LISTS files)
    file(RENAME "pending/${file}" "${file}")
endforeach()
