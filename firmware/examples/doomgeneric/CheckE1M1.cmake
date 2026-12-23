# Doom 1.9 shareware, -warp 1 1 -skill 3, first tic, raw 320 x 200 indices.
# A shared renderer change must not silently move the native and guest targets together.
cmake_minimum_required(VERSION 3.28)
set(expected d52e4c6b5a93bef31d1439678d8d529c3970f97e26b559cb31bde6e3d325511f)
file(SHA256 "${OUTPUT}.tmp" actual)
if(NOT actual STREQUAL expected)
    message(FATAL_ERROR "Unexpected E1M1 frame SHA-256 ${actual}, expected ${expected}")
endif()
file(RENAME "${OUTPUT}.tmp" "${OUTPUT}")
