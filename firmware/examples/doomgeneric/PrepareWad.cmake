cmake_minimum_required(VERSION 3.28)
include("${CMAKE_CURRENT_LIST_DIR}/../../../cmake/Download.cmake")
set(expected 1d7d43be501e67d927e415e0b8f3e29c3bf33075e859721816f652a526cac771)
cmake_path(GET OUTPUT PARENT_PATH directory)
file(MAKE_DIRECTORY "${directory}")
if(INPUT)
    file(SHA256 "${INPUT}" actual)
    if(NOT actual STREQUAL expected)
        message(FATAL_ERROR "Expected Doom 1.9 shareware IWAD (SHA-256 ${expected}), got ${actual}")
    endif()
endif()
if(EXISTS "${OUTPUT}")
    file(SHA256 "${OUTPUT}" cached)
    if(cached STREQUAL expected)
        return()
    endif()
endif()
if(INPUT)
    file(COPY_FILE "${INPUT}" "${OUTPUT}.tmp")
    doom_cpu_verify_staged("${OUTPUT}.tmp" SHA256 "${expected}" "IWAD")
else()
    doom_cpu_download(
        "https://raw.githubusercontent.com/Akbar30Bill/DOOM_wads/master/doom1.wad"
        "${OUTPUT}.tmp"
        SHA256
        "${expected}"
        "IWAD"
    )
endif()
file(RENAME "${OUTPUT}.tmp" "${OUTPUT}")
