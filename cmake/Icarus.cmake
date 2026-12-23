include_guard(GLOBAL)
include(ExternalProject)
include("${CMAKE_CURRENT_LIST_DIR}/Bison.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/Flex.cmake")

block()
    find_program(GNU_MAKE_EXECUTABLE NAMES gmake make REQUIRED)
    ExternalProject_Get_Property(bison INSTALL_DIR)
    set(yacc "${INSTALL_DIR}/bin/bison")
    ExternalProject_Get_Property(flex INSTALL_DIR)
    set(lex "${INSTALL_DIR}/bin/flex")
    set(cxxflags "-O2 ${CMAKE_CXX_FLAGS}")
    set(linkflags)
    if(APPLE)
        # Icarus 13.0 uses _NSGetExecutablePath without its declaration.
        list(TRANSFORM autoconf_compiler APPEND " -include mach-o/dyld.h" REGEX "^CFLAGS=")
    endif()
    if(CMAKE_OSX_SYSROOT)
        string(APPEND cxxflags " -isysroot ${CMAKE_OSX_SYSROOT}")
        # The final ivl and vvp links omit both CPPFLAGS and CXXFLAGS.
        set(linkflags "LDFLAGS=$ENV{LDFLAGS} -isysroot ${CMAKE_OSX_SYSROOT}")
    endif()

    # The release tag needs Autoconf and gperf. Check them only when this
    # simulator is requested. Use the project parsers even on macOS.
    set(iverilog_prefix "${DOOM_CPU_TOOLCHAIN_DIR}/iverilog")
    ExternalProject_Add(
        iverilog
        EXCLUDE_FROM_ALL TRUE
        DEPENDS bison flex
        PREFIX "${iverilog_prefix}"
        DOWNLOAD_DIR "${DOOM_CPU_DOWNLOAD_DIR}"
        DOWNLOAD_NAME iverilog-13.0.tar.gz
        URL "https://codeload.github.com/steveicarus/iverilog/tar.gz/refs/tags/v13_0"
        URL_HASH SHA256=c897bbfa9848688982c6d5c30529fc29d68df0b9ff22ffa73bad89db73a7ce49
        INSTALL_DIR "${iverilog_prefix}/install"
        PATCH_COMMAND sh -e autoconf.sh
        CONFIGURE_COMMAND
            <SOURCE_DIR>/configure "--prefix=<INSTALL_DIR>" ${autoconf_compiler}
            "CXX=${CMAKE_CXX_COMPILER}" "CXXFLAGS=${cxxflags}" ${linkflags} "YACC=${yacc}"
            "LEX=${lex}"
        BUILD_COMMAND "${GNU_MAKE_EXECUTABLE}" -j4
        INSTALL_COMMAND "${GNU_MAKE_EXECUTABLE}" install
        INSTALL_BYPRODUCTS "<INSTALL_DIR>/bin/iverilog" "<INSTALL_DIR>/bin/vvp"
    )
endblock()
