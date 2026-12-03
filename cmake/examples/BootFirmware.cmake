include_guard(GLOBAL)

function(doom_cpu_assemble_rom name firmware output)
    set(tools "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin")
    add_custom_command(
        OUTPUT "${output}/${name}.o"
        COMMAND "${tools}/llvm-mc" --triple=rd32i --filetype=obj -I "${output}" "${firmware}" -o "${output}/${name}.o"
        DEPENDS "${firmware}" "${output}/soc.inc" "${tools}/llvm-mc"
        VERBATIM
    )
    add_custom_command(
        OUTPUT "${output}/${name}.bin"
        COMMAND "${tools}/llvm-objcopy" --only-section=.text -O binary "${output}/${name}.o" "${output}/${name}.bin"
        DEPENDS "${output}/${name}.o" "${tools}/llvm-objcopy"
        VERBATIM
    )
endfunction()

block()
    set(output "${PROJECT_BINARY_DIR}/targets/boot-ok-sim")
    get_property(profile TARGET boot-ok-sim PROPERTY DOOM_CPU_SIM_CONFIG)
    get_property(symbols GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.ASM")
    file(CONFIGURE OUTPUT "${output}/soc.inc" CONTENT "@symbols@" @ONLY)
    doom_cpu_assemble_rom(boot "${PROJECT_SOURCE_DIR}/firmware/examples/boot_ok/boot.S" "${output}")
    doom_cpu_assemble_rom(stack "${PROJECT_SOURCE_DIR}/firmware/examples/stack/stack.S" "${output}")
    add_custom_target(boot-ok-rom DEPENDS "${output}/boot.bin")
    add_dependencies(boot-ok-rom llvm-mc llvm-objcopy)
    add_custom_target(stack-rom DEPENDS "${output}/stack.bin")
    add_dependencies(stack-rom llvm-mc llvm-objcopy)
    add_dependencies(boot-ok-sim boot-ok-rom stack-rom)
endblock()
