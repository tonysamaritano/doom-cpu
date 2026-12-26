cmake_minimum_required(VERSION 3.28)
if(NOT CACHE_DIR OR NOT BIN_DIR OR NOT PYTHON)
    message(FATAL_ERROR "NuttX inputs require CACHE_DIR, BIN_DIR and PYTHON")
endif()

function(verified_input url algorithm expected)
    get_filename_component(name "${url}" NAME)
    set(path "${CACHE_DIR}/${name}")
    if(NOT EXISTS "${path}")
        if(OFFLINE)
            message(FATAL_ERROR "Missing offline input ${name}")
        endif()
        file(
            DOWNLOAD "${url}"
            "${path}.part"
            TLS_VERIFY ON
            EXPECTED_HASH "${algorithm}=${expected}"
        )
        file(RENAME "${path}.part" "${path}" NO_REPLACE)
    endif()
    file(${algorithm} "${path}" actual)
    if(NOT actual STREQUAL expected)
        message(FATAL_ERROR "Unexpected ${algorithm} for ${path}")
    endif()
    message(STATUS "Verified ${name}")
endfunction()

file(MAKE_DIRECTORY "${CACHE_DIR}")
include("${CMAKE_CURRENT_LIST_DIR}/Release.cmake")
set(apache "https://downloads.apache.org/nuttx/${nuttx_version}")
verified_input(
    "${apache}/${nuttx_os}"
    SHA512
    b811f48cb19b047b393426aa7bccad76cb2f4d5fb070a97436d6b089de239d589b6db590ececbe3018b430b7c2e33fe8f8c5f675bbcee08c7905508753a61054
)
verified_input(
    "${apache}/${nuttx_apps}"
    SHA512
    adf2fcbe8ab94288717ab6d455c7bf9d2a41afd7a531d56760cd51994c8858c6f26ea3568b0b1a73287f7f6bfd38664c7ac2721c034c3cd6cdb776b8a2d51a85
)
set(wheel "kconfiglib-14.1.0-py2.py3-none-any.whl")
verified_input(
    "https://files.pythonhosted.org/packages/8a/f1/d98a89231e779b079b977590efcc31249d959c8f1d4b5858cad69695ff9c/${wheel}"
    SHA256
    edcd35a20e7e138a9a9e96149027f805f785e818d2eae400b6fa8b0c8845114a
)

# NuttX invokes these programs by name. Import directly from the verified
# pure Python wheel, with no user site, PYTHONPATH or system site packages.
foreach(tool IN ITEMS olddefconfig savedefconfig setconfig)
    file(
        CONFIGURE
        OUTPUT "${BIN_DIR}/${tool}"
        CONTENT
            [=[#!/bin/sh
exec "@PYTHON@" -I -S -B -c '
import sys
sys.argv[0] = "@tool@"
sys.path.insert(0, sys.argv.pop(1))
from @tool@ import main
main()
' "@CACHE_DIR@/@wheel@" "$@"
]=]
        @ONLY
    )
    file(
        CHMOD "${BIN_DIR}/${tool}"
        PERMISSIONS
            OWNER_READ
            OWNER_WRITE
            OWNER_EXECUTE
            GROUP_READ
            GROUP_EXECUTE
            WORLD_READ
            WORLD_EXECUTE
    )
endforeach()
