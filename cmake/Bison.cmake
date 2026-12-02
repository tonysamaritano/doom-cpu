include_guard(GLOBAL)
include(ExternalProject)

block()
    find_program(GNU_MAKE_EXECUTABLE NAMES gmake make REQUIRED)

    set(bison_version 3.8.2)
    set(bison_prefix "${DOOM_CPU_TOOLCHAIN_DIR}/bison")
    set(bison_cflags "-O2 ${CMAKE_C_FLAGS}")
    if(CMAKE_OSX_SYSROOT)
        string(APPEND bison_cflags " -isysroot ${CMAKE_OSX_SYSROOT}")
    endif()

    ExternalProject_Add(bison
        PREFIX "${bison_prefix}"
        DOWNLOAD_DIR "${DOOM_CPU_DOWNLOAD_DIR}"
        URL "https://ftp.gnu.org/gnu/bison/bison-${bison_version}.tar.xz"
        URL_HASH SHA256=9bba0214ccf7f1079c5d59210045227bcf619519840ebfa80cd3849cff5a5bf2
        INSTALL_DIR "${bison_prefix}/install"
        CONFIGURE_COMMAND
            <SOURCE_DIR>/configure "--prefix=<INSTALL_DIR>" --disable-nls
            "CC=${CMAKE_C_COMPILER}" "CFLAGS=${bison_cflags}"
        # Build the parser generator and install its runtime data without Texinfo.
        BUILD_COMMAND "${GNU_MAKE_EXECUTABLE}" src/bison
        INSTALL_COMMAND "${GNU_MAKE_EXECUTABLE}"
            install-binPROGRAMS install-dist_pkgdataDATA install-dist_m4sugarDATA
            install-dist_skeletonsDATA install-dist_xsltDATA
        INSTALL_BYPRODUCTS "<INSTALL_DIR>/bin/bison"
    )
endblock()
