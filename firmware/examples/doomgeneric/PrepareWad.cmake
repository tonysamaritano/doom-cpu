cmake_minimum_required(VERSION 3.28)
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
else()
    file(
        DOWNLOAD "https://raw.githubusercontent.com/Akbar30Bill/DOOM_wads/master/doom1.wad"
        "${OUTPUT}.tmp"
        EXPECTED_HASH "SHA256=${expected}"
        TLS_VERIFY ON
    )
endif()
file(RENAME "${OUTPUT}.tmp" "${OUTPUT}")
