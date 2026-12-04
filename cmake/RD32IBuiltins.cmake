include_guard(GLOBAL)

# Compiler-emitted arithmetic calls use the same two-register i64 ABI as C.
set(rd32i_builtins_dir "${DOOM_CPU_TOOLCHAIN_DIR}/rd32i-builtins")
set(rd32i_builtins_archive "${rd32i_builtins_dir}/libclang_rt.builtins.a")
block()
    set(source "${PROJECT_SOURCE_DIR}/toolchain/llvm-project/compiler-rt/lib/builtins")
    set(tools "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin")
    file(MAKE_DIRECTORY "${rd32i_builtins_dir}")
    set(objects "${rd32i_builtins_dir}/mulsi3.o")
    add_custom_command(
        OUTPUT "${rd32i_builtins_dir}/mulsi3.o"
        COMMAND "${tools}/llvm-mc" --triple=rd32i --filetype=obj
            "${source}/rd32i/mulsi3.S" -o "${rd32i_builtins_dir}/mulsi3.o"
        DEPENDS "${tools}/llvm-mc" "${source}/rd32i/mulsi3.S"
        VERBATIM
    )
    foreach(builtin IN ITEMS udivdi3 umoddi3)
        doom_cpu_compile_c(${builtin} "${source}/${builtin}.c" "${rd32i_builtins_dir}" O2)
        list(APPEND objects "${rd32i_builtins_dir}/${builtin}.o")
    endforeach()
    add_custom_command(
        OUTPUT "${rd32i_builtins_archive}"
        COMMAND "${CMAKE_COMMAND}" -E rm -f "${rd32i_builtins_archive}.tmp"
        COMMAND "${tools}/llvm-ar" rcs "${rd32i_builtins_archive}.tmp" ${objects}
        COMMAND "${CMAKE_COMMAND}" -E rename "${rd32i_builtins_archive}.tmp" "${rd32i_builtins_archive}"
        DEPENDS ${objects} "${tools}/llvm-ar" "${CMAKE_CURRENT_LIST_FILE}"
        VERBATIM
    )
    add_custom_target(rd32i-builtins DEPENDS "${rd32i_builtins_archive}")
    add_dependencies(rd32i-builtins llvm-mc llvm-archive-tools clang)
endblock()
