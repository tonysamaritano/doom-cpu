include_guard(GLOBAL)
include(ExternalProject)
include("${CMAKE_CURRENT_LIST_DIR}/Autoconf.cmake")

block()
    find_program(GNU_MAKE_EXECUTABLE NAMES gmake make REQUIRED)

    set(bison_version 3.8.2)
    set(bison_prefix "${DOOM_CPU_TOOLCHAIN_DIR}/bison")
    ExternalProject_Add(
        bison
        EXCLUDE_FROM_ALL TRUE
        PREFIX "${bison_prefix}"
        DOWNLOAD_DIR "${DOOM_CPU_DOWNLOAD_DIR}"
        URL "https://ftp.gnu.org/gnu/bison/bison-${bison_version}.tar.xz"
        URL_HASH SHA256=9bba0214ccf7f1079c5d59210045227bcf619519840ebfa80cd3849cff5a5bf2
        DOWNLOAD_EXTRACT_TIMESTAMP TRUE
        INSTALL_DIR "${bison_prefix}/install"
        CONFIGURE_COMMAND
            <SOURCE_DIR>/configure "--prefix=<INSTALL_DIR>" --disable-nls ${autoconf_compiler}
        # Build the parser generator and install its runtime data without Texinfo.
        BUILD_COMMAND
            "${GNU_MAKE_EXECUTABLE}" -f Makefile -f "${CMAKE_CURRENT_LIST_DIR}/bison-headers.mk"
            bison-headers
        COMMAND "${GNU_MAKE_EXECUTABLE}" src/bison
        INSTALL_COMMAND
            "${GNU_MAKE_EXECUTABLE}" install-binPROGRAMS install-dist_pkgdataDATA
            install-dist_m4sugarDATA install-dist_skeletonsDATA install-dist_xsltDATA
        INSTALL_BYPRODUCTS "<INSTALL_DIR>/bin/bison"
    )
    ExternalProject_Add_StepDependencies(bison build "${CMAKE_CURRENT_LIST_DIR}/bison-headers.mk")
endblock()
