# Keep the prototype optional. A normal configure never fetches LVGL.
include("${PROJECT_SOURCE_DIR}/cmake/Download.cmake")
set(revision c016f72d4c125098287be5e83c0f1abed4706ee5)
set(digest e3440909b82bd6683fa632323169678181a41ab7b76acb2df1b038ecf90d5894)
set(archive "${DOOM_CPU_DOWNLOAD_DIR}/lvgl-${revision}.tar.gz")
set(root "${PROJECT_BINARY_DIR}/targets/lvgl-${revision}")
if(NOT EXISTS "${archive}")
    file(MAKE_DIRECTORY "${DOOM_CPU_DOWNLOAD_DIR}")
    doom_cpu_download(
        "https://codeload.github.com/lvgl/lvgl/tar.gz/${revision}"
        "${archive}.part"
        SHA256
        ${digest}
        LVGL
    )
    file(RENAME "${archive}.part" "${archive}")
endif()
file(SHA256 "${archive}" actual)
if(NOT actual STREQUAL digest)
    message(FATAL_ERROR "Unexpected LVGL hash in ${archive}")
endif()
if(NOT EXISTS "${root}/.complete")
    file(
        ARCHIVE_EXTRACT
        INPUT "${archive}"
        DESTINATION "${PROJECT_BINARY_DIR}/targets"
        PATTERNS
            "lvgl-${revision}/src/*"
            "lvgl-${revision}/lvgl.h"
            "lvgl-${revision}/lv_version.h"
            "lvgl-${revision}/LICENCE.txt"
    )
    file(TOUCH "${root}/.complete")
endif()

# No LVGL widgets, display drivers, demos or platform backends.
set(lvgl_sources "${root}/src/lv_init.c")
foreach(
    part
    IN
    ITEMS
        core
        display
        draw
        draw/convert
        draw/sw
        draw/sw/blend
        indev
        libs/bin_decoder
        misc
        misc/cache
        misc/cache/class
        misc/cache/instance
        stdlib
        stdlib/clib
        themes
        tick
)
    file(GLOB files "${root}/src/${part}/*.c")
    list(APPEND lvgl_sources ${files})
endforeach()
foreach(
    file
    IN
    ITEMS font/lv_font font/lv_font_fmt_txt osal/lv_os osal/lv_os_none layouts/lv_layout
)
    list(APPEND lvgl_sources "${root}/src/${file}.c")
endforeach()
