include_guard(GLOBAL)

block()
    set(tools "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin")
    set(firmware "${PROJECT_SOURCE_DIR}/firmware/examples/boot_ok/boot.S")
    set(output "${PROJECT_BINARY_DIR}/targets/boot-ok-sim")
    add_custom_command(
        OUTPUT "${output}/boot.o"
        COMMAND "${CMAKE_COMMAND}" -E make_directory "${output}"
        COMMAND "${tools}/llvm-mc" --triple=rd32i --filetype=obj "${firmware}" -o "${output}/boot.o"
        DEPENDS "${firmware}" "${tools}/llvm-mc"
        VERBATIM
    )
    add_custom_command(
        OUTPUT "${output}/boot.bin"
        COMMAND "${tools}/llvm-objcopy" --only-section=.text -O binary "${output}/boot.o" "${output}/boot.bin"
        DEPENDS "${output}/boot.o" "${tools}/llvm-objcopy"
        VERBATIM
    )
    add_custom_target(boot-ok-rom DEPENDS "${output}/boot.bin")
    add_dependencies(boot-ok-rom llvm-mc llvm-objcopy)
    add_dependencies(boot-ok-sim boot-ok-rom)
endblock()
