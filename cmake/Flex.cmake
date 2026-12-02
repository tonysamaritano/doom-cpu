include_guard(GLOBAL)
include(ExternalProject)

block()
    find_program(GNU_MAKE_EXECUTABLE NAMES gmake make REQUIRED)

    set(flex_version 2.6.4)
    set(flex_prefix "${DOOM_CPU_TOOLCHAIN_DIR}/flex")
    set(flex_cflags "-O2 ${CMAKE_C_FLAGS}")
    if(CMAKE_OSX_SYSROOT)
        string(APPEND flex_cflags " -isysroot ${CMAKE_OSX_SYSROOT}")
    endif()

    ExternalProject_Add(flex
        PREFIX "${flex_prefix}"
        DOWNLOAD_DIR "${DOOM_CPU_DOWNLOAD_DIR}"
        URL "https://github.com/westes/flex/releases/download/v${flex_version}/flex-${flex_version}.tar.gz"
        URL_HASH SHA256=e87aae032bf07c26f85ac0ed3250998c37621d95f8bd748b31f15b33c45ee995
        INSTALL_DIR "${flex_prefix}/install"
        CONFIGURE_COMMAND
            <SOURCE_DIR>/configure "--prefix=<INSTALL_DIR>" --disable-nls
            "CC=${CMAKE_C_COMPILER}" "CFLAGS=${flex_cflags}"
        BUILD_COMMAND "${GNU_MAKE_EXECUTABLE}" -C src
        INSTALL_COMMAND "${GNU_MAKE_EXECUTABLE}" -C src install
        INSTALL_BYPRODUCTS
            "<INSTALL_DIR>/bin/flex"
            "<INSTALL_DIR>/include/FlexLexer.h"
    )
endblock()
