include_guard(GLOBAL)
include(ExternalProject)
include("${CMAKE_CURRENT_LIST_DIR}/Autoconf.cmake")

block()
    find_program(GNU_MAKE_EXECUTABLE NAMES gmake make REQUIRED)

    set(flex_version 2.6.4)
    set(flex_prefix "${DOOM_CPU_TOOLCHAIN_DIR}/flex")
    ExternalProject_Add(
        flex
        EXCLUDE_FROM_ALL TRUE
        PREFIX "${flex_prefix}"
        DOWNLOAD_DIR "${DOOM_CPU_DOWNLOAD_DIR}"
        URL
            "https://github.com/westes/flex/releases/download/v${flex_version}/flex-${flex_version}.tar.gz"
        URL_HASH SHA256=e87aae032bf07c26f85ac0ed3250998c37621d95f8bd748b31f15b33c45ee995
        # Keep the release's generated files newer than their Autotools inputs.
        # Extraction order alone can trigger a rebuild with aclocal-1.15.
        DOWNLOAD_EXTRACT_TIMESTAMP TRUE
        INSTALL_DIR "${flex_prefix}/install"
        CONFIGURE_COMMAND
            <SOURCE_DIR>/configure "--prefix=<INSTALL_DIR>" --disable-nls ${autoconf_compiler}
        BUILD_COMMAND "${GNU_MAKE_EXECUTABLE}" -C src
        INSTALL_COMMAND "${GNU_MAKE_EXECUTABLE}" -C src install
        INSTALL_BYPRODUCTS "<INSTALL_DIR>/bin/flex" "<INSTALL_DIR>/include/FlexLexer.h"
    )
endblock()
