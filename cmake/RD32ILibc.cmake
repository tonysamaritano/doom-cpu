include_guard(GLOBAL)

set(rd32i_libc_build "${DOOM_CPU_TOOLCHAIN_DIR}/rd32i-libc")
set(rd32i_libc_include "${rd32i_libc_build}/libc/include")
set(rd32i_libc_archive "${rd32i_libc_build}/libc/lib/libc.a")

block()
    set(source "${PROJECT_SOURCE_DIR}/toolchain/llvm-project")
    set(llvm "${DOOM_CPU_TOOLCHAIN_DIR}/llvm")
    set(cache "${CMAKE_CURRENT_LIST_DIR}/toolchains/RD32ILibcCache.cmake")
    set(fork_config "${source}/libc/config/baremetal")
    set(config "${rd32i_libc_build}/config")
    set(local_config "${CMAKE_CURRENT_LIST_DIR}/toolchains/rd32i-libc")
    configure_file("${local_config}/entrypoints.txt" "${config}/entrypoints.txt" COPYONLY)
    configure_file("${local_config}/headers.txt" "${config}/headers.txt" COPYONLY)

    # LLVM libc generates its public headers with Python and PyYAML.
    find_program(DOOM_CPU_LIBC_PYTHON NAMES python3)
    set(merge_config "${local_config}/merge-config.py")
    add_custom_command(
        OUTPUT "${config}/config.json"
        COMMAND
            "${DOOM_CPU_LIBC_PYTHON}" -B "${merge_config}" "${fork_config}/config.json"
            "${fork_config}/rd32i/config.json" "${config}/config.json"
        DEPENDS "${merge_config}" "${fork_config}/config.json" "${fork_config}/rd32i/config.json"
        VERBATIM
    )
    add_custom_target(
        llvm-archive-tools
        COMMAND "${CMAKE_COMMAND}" --build "${llvm}" --parallel 4 --target llvm-ar llvm-ranlib
        DEPENDS "${llvm}/CMakeCache.txt"
        BYPRODUCTS "${llvm}/bin/llvm-ar" "${llvm}/bin/llvm-ranlib"
        USES_TERMINAL
        VERBATIM
    )
    add_custom_command(
        OUTPUT "${rd32i_libc_build}/CMakeCache.txt" "${rd32i_libc_build}/build.ninja"
        COMMAND
            "${CMAKE_COMMAND}" -S "${source}/runtimes" -B "${rd32i_libc_build}" -G Ninja
            -DRUNTIMES_TARGET_TRIPLE=rd32i-unknown-none-elf -C "${cache}" -DCMAKE_BUILD_TYPE=Release
            "-DLIBC_CONFIG_PATH=${config}" "-DCMAKE_C_COMPILER=${llvm}/bin/clang"
            "-DCMAKE_CXX_COMPILER=${llvm}/bin/clang++" "-DCMAKE_AR=${llvm}/bin/llvm-ar"
            "-DCMAKE_RANLIB=${llvm}/bin/llvm-ranlib" "-DPython3_EXECUTABLE=${DOOM_CPU_LIBC_PYTHON}"
        DEPENDS
            "${cache}"
            "${source}/libc/cmake/caches/baremetal_common.cmake"
            "${config}/config.json"
            "${config}/entrypoints.txt"
            "${config}/headers.txt"
            "${fork_config}/rd32i/entrypoints.txt"
            "${fork_config}/rd32i/headers.txt"
            "${source}/cmake/Modules/LLVMVersion.cmake"
            "${CMAKE_CURRENT_LIST_FILE}"
            "${llvm}/bin/clang"
            "${llvm}/bin/llvm-ar"
            "${llvm}/bin/llvm-ranlib"
        VERBATIM
    )
    add_custom_target(
        rd32i-libc
        COMMAND "${CMAKE_COMMAND}" --build "${rd32i_libc_build}" --parallel 4 --target libc
        DEPENDS "${rd32i_libc_build}/CMakeCache.txt"
        BYPRODUCTS
            "${rd32i_libc_archive}"
            "${rd32i_libc_include}/ctype.h"
            "${rd32i_libc_include}/errno.h"
            "${rd32i_libc_include}/stdio.h"
            "${rd32i_libc_include}/stdlib.h"
            "${rd32i_libc_include}/string.h"
            "${rd32i_libc_include}/strings.h"
        USES_TERMINAL
        VERBATIM
    )
    add_dependencies(rd32i-libc clang llvm-archive-tools)
endblock()
