include_guard(GLOBAL)

block()
    set(source_dir "${PROJECT_SOURCE_DIR}/toolchain/llvm-project/llvm")
    set(binary_dir "${DOOM_CPU_TOOLCHAIN_DIR}/llvm")
    if(CMAKE_OSX_SYSROOT)
        set(sdk_arg "-DCMAKE_OSX_SYSROOT:PATH=${CMAKE_OSX_SYSROOT}")
    endif()

    add_custom_command(
        OUTPUT "${binary_dir}/CMakeCache.txt" "${binary_dir}/build.ninja"
        COMMAND
            "${CMAKE_COMMAND}" -S "${source_dir}" -B "${binary_dir}" -G Ninja
            "-DCMAKE_C_COMPILER=${CMAKE_C_COMPILER}" "-DCMAKE_CXX_COMPILER=${CMAKE_CXX_COMPILER}"
            ${sdk_arg} -DCMAKE_BUILD_TYPE=Release "-DLLVM_ENABLE_PROJECTS=clang;lld"
            -DLLVM_TARGETS_TO_BUILD= -DLLVM_EXPERIMENTAL_TARGETS_TO_BUILD=RD32I
            -DLLVM_DEFAULT_TARGET_TRIPLE=rd32i-unknown-none-elf -DLLVM_TOOL_LLVM_DRIVER_BUILD=OFF
        DEPENDS "${CMAKE_CURRENT_LIST_FILE}"
        VERBATIM
    )
    foreach(
        tool
        IN
        ITEMS llvm-mc llvm-objcopy llvm-readobj llvm-objdump lld llc clang
    )
        # Board CI restores only the guest tools, never a Ninja build tree.
        if(DOOM_CPU_CACHED_GUEST_TOOLS AND tool MATCHES "^(llvm-mc|llvm-objcopy|lld|clang)$")
            if(NOT EXISTS "${binary_dir}/bin/${tool}")
                message(FATAL_ERROR "Incomplete guest tool cache, missing ${tool}")
            endif()
            add_custom_target(${tool} DEPENDS "${binary_dir}/bin/${tool}")
            continue()
        endif()
        add_custom_target(
            ${tool}
            COMMAND "${CMAKE_COMMAND}" --build "${binary_dir}" --target ${tool} --parallel 4
            DEPENDS "${binary_dir}/CMakeCache.txt"
            BYPRODUCTS "${binary_dir}/bin/${tool}"
            USES_TERMINAL
            VERBATIM
        )
    endforeach()
    set(mc_tests "${source_dir}/test/MC/RD32I")
    set(link_tests "${source_dir}/../lld/test/ELF/rd32i")
    set(codegen_tests "${source_dir}/test/CodeGen/RD32I")
    foreach(suite IN ITEMS mc link codegen)
        set(test_tools
            FileCheck
            llvm-config
            llvm-readobj
            count
            not
        )
        if(suite STREQUAL "codegen" OR suite STREQUAL "link")
            list(APPEND test_tools split-file)
        endif()
        add_custom_target(
            check-rd32i-${suite}
            COMMAND "${CMAKE_COMMAND}" --build "${binary_dir}" --parallel 4 --target ${test_tools}
            COMMAND "${binary_dir}/bin/llvm-lit" -sv "${${suite}_tests}"
            USES_TERMINAL
            VERBATIM
        )
        add_dependencies(check-rd32i-${suite} llvm-mc)
    endforeach()
    add_dependencies(check-rd32i-link lld)
    add_dependencies(check-rd32i-codegen llc)
    add_custom_target(
        check-rd32i-clang
        COMMAND
            "${CMAKE_COMMAND}" --build "${binary_dir}" --parallel 4 --target FileCheck llvm-config
            llvm-readobj count not
        COMMAND
            "${binary_dir}/bin/llvm-lit" -sv
            "${source_dir}/../clang/test/CodeGen/rd32i-freestanding.c"
            "${source_dir}/../clang/test/CodeGen/rd32i-m.c"
            "${source_dir}/../clang/test/CodeGen/rd32i-d.c"
            "${source_dir}/../clang/test/CodeGen/rd32i-unroll.c"
            "${source_dir}/../clang/test/Driver/rd32i-march.s"
        USES_TERMINAL
        VERBATIM
    )
    add_dependencies(check-rd32i-clang clang)
endblock()
