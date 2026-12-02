include_guard(GLOBAL)
include(ExternalProject)
include("${CMAKE_CURRENT_LIST_DIR}/Bison.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/Flex.cmake")

block()
    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    find_program(NINJA_EXECUTABLE NAMES ninja REQUIRED)

    ExternalProject_Get_Property(bison INSTALL_DIR)
    set(bison_executable "${INSTALL_DIR}/bin/bison")
    ExternalProject_Get_Property(flex INSTALL_DIR)
    set(flex_executable "${INSTALL_DIR}/bin/flex")

    set(yosys_version 0.69)
    set(yosys_prefix "${DOOM_CPU_TOOLCHAIN_DIR}/yosys")
    if(CMAKE_OSX_SYSROOT)
        set(yosys_sdk_arg "-DCMAKE_OSX_SYSROOT:STRING=${CMAKE_OSX_SYSROOT}")
    endif()

    # The release bundles ABC. Keep optional host libraries out of this CLI build.
    ExternalProject_Add(yosys
        DEPENDS bison flex
        PREFIX "${yosys_prefix}"
        DOWNLOAD_DIR "${DOOM_CPU_DOWNLOAD_DIR}"
        DOWNLOAD_NAME "yosys-${yosys_version}.tar.gz"
        URL "https://github.com/YosysHQ/yosys/releases/download/v${yosys_version}/yosys.tar.gz"
        URL_HASH SHA256=6dad6412cae417f5a53e2c943c2aee160162cfc1bdd31669230da1b7e3522571
        INSTALL_DIR "${yosys_prefix}/install"
        CMAKE_GENERATOR Ninja
        CMAKE_ARGS
            "-DCMAKE_MAKE_PROGRAM:FILEPATH=${NINJA_EXECUTABLE}"
            "-DCMAKE_C_COMPILER:FILEPATH=${CMAKE_C_COMPILER}"
            "-DCMAKE_CXX_COMPILER:FILEPATH=${CMAKE_CXX_COMPILER}"
            "-DCMAKE_BUILD_TYPE:STRING=Release"
            "-DCMAKE_INSTALL_PREFIX:PATH=<INSTALL_DIR>"
            "-DBISON_EXECUTABLE:FILEPATH=${bison_executable}"
            "-DFLEX_EXECUTABLE:FILEPATH=${flex_executable}"
            "-DPython3_EXECUTABLE:FILEPATH=${Python3_EXECUTABLE}"
            "-DBUILD_SHARED_LIBS:BOOL=OFF"
            # Use the release archive's revision metadata instead of the parent checkout.
            "-DCMAKE_DISABLE_FIND_PACKAGE_Git:BOOL=ON"
            "-DCMAKE_DISABLE_FIND_PACKAGE_PkgConfig:BOOL=ON"
            "-DYOSYS_ENABLE_UNIT_TESTS:BOOL=OFF"
            "-DYOSYS_WITHOUT_SLANG:BOOL=ON"
            ${yosys_sdk_arg}
        INSTALL_BYPRODUCTS
            "<INSTALL_DIR>/bin/yosys"
            "<INSTALL_DIR>/bin/yosys-abc"
    )
endblock()
