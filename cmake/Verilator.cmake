include_guard(GLOBAL)
include(ExternalProject)
include("${CMAKE_CURRENT_LIST_DIR}/Flex.cmake")

block()
    find_package(BISON REQUIRED)
    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    find_program(NINJA_EXECUTABLE NAMES ninja REQUIRED)

    ExternalProject_Get_Property(flex INSTALL_DIR)
    set(flex_install_dir "${INSTALL_DIR}")

    set(verilator_version 5.054)
    set(verilator_prefix "${DOOM_CPU_TOOLCHAIN_DIR}/verilator")
    set(verilator_sdk_arg)
    if(CMAKE_OSX_SYSROOT)
        set(verilator_sdk_arg "-DCMAKE_OSX_SYSROOT:PATH=${CMAKE_OSX_SYSROOT}")
    endif()

    ExternalProject_Add(verilator
        DEPENDS flex
        PREFIX "${verilator_prefix}"
        DOWNLOAD_DIR "${DOOM_CPU_DOWNLOAD_DIR}"
        DOWNLOAD_NAME "verilator-${verilator_version}.tar.gz"
        URL "https://codeload.github.com/verilator/verilator/tar.gz/refs/tags/v${verilator_version}"
        URL_HASH SHA256=18658731b46922ef660bcb650be0aa503d751e5c17eb9d4644fdfabb11835198
        INSTALL_DIR "${verilator_prefix}/install"
        CMAKE_GENERATOR Ninja
        CMAKE_ARGS
            "-DCMAKE_MAKE_PROGRAM:FILEPATH=${NINJA_EXECUTABLE}"
            "-DCMAKE_CXX_COMPILER:FILEPATH=${CMAKE_CXX_COMPILER}"
            "-DCMAKE_BUILD_TYPE:STRING=Release"
            "-DCMAKE_INSTALL_PREFIX:PATH=<INSTALL_DIR>"
            "-DBISON_EXECUTABLE:FILEPATH=${BISON_EXECUTABLE}"
            "-DFLEX_EXECUTABLE:FILEPATH=${flex_install_dir}/bin/flex"
            "-DFLEX_INCLUDE_DIR:PATH=${flex_install_dir}/include"
            "-DPython3_EXECUTABLE:FILEPATH=${Python3_EXECUTABLE}"
            "-DOBJCACHE_ENABLED:BOOL=OFF"
            ${verilator_sdk_arg}
        INSTALL_BYPRODUCTS
            "<INSTALL_DIR>/bin/verilator"
            "<INSTALL_DIR>/verilator-config.cmake"
    )
endblock()
