include_guard(GLOBAL)

function(doom_cpu_assemble_object name firmware output)
    set(tools "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin")
    add_custom_command(
        OUTPUT "${output}/${name}.o"
        COMMAND "${tools}/llvm-mc" --triple=rd32i --filetype=obj -I "${output}" "${firmware}" -o "${output}/${name}.o"
        DEPENDS "${firmware}" "${output}/soc.inc" "${tools}/llvm-mc"
        VERBATIM
    )
endfunction()

function(doom_cpu_link_rom name output)
    set(tools "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin")
    set(script "${PROJECT_SOURCE_DIR}/firmware/common/rom.ld")
    add_custom_command(
        OUTPUT "${output}/${name}.elf"
        COMMAND "${tools}/lld" -flavor gnu -L "${output}" -T "${script}" ${ARGN} -o "${output}/${name}.elf"
        DEPENDS "${tools}/lld" "${script}" "${output}/memory.ld" ${ARGN}
        VERBATIM
    )
    add_custom_command(
        OUTPUT "${output}/${name}.bin"
        COMMAND "${tools}/llvm-objcopy" --only-section=.text --only-section=.rodata --only-section=.data -O binary "${output}/${name}.elf" "${output}/${name}.bin"
        DEPENDS "${output}/${name}.elf" "${tools}/llvm-objcopy"
        VERBATIM
    )
endfunction()

block()
    set(output "${PROJECT_BINARY_DIR}/targets/boot-ok-sim")
    get_property(profile TARGET boot-ok-sim PROPERTY DOOM_CPU_SIM_CONFIG)
    get_property(symbols GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.ASM")
    get_property(regions GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.REGIONS")
    file(CONFIGURE OUTPUT "${output}/memory.ld" CONTENT "MEMORY {\n@regions@}\n" @ONLY)
    file(CONFIGURE OUTPUT "${output}/soc.inc" CONTENT "@symbols@" @ONLY)
    doom_cpu_assemble_object(putc "${PROJECT_SOURCE_DIR}/firmware/common/putc.S" "${output}")
    doom_cpu_assemble_object(boot "${PROJECT_SOURCE_DIR}/firmware/examples/boot_ok/boot.S" "${output}")
    doom_cpu_assemble_object(stack "${PROJECT_SOURCE_DIR}/firmware/examples/stack/stack.S" "${output}")
    doom_cpu_assemble_object(crt0 "${PROJECT_SOURCE_DIR}/firmware/common/crt0.S" "${output}")
    doom_cpu_assemble_object(globals "${PROJECT_SOURCE_DIR}/firmware/examples/globals/main.S" "${output}")
    doom_cpu_link_rom(globals "${output}" "${output}/crt0.o" "${output}/globals.o" "${output}/putc.o")
    doom_cpu_link_rom(boot "${output}" "${output}/boot.o" "${output}/putc.o")
    doom_cpu_link_rom(stack "${output}" "${output}/stack.o" "${output}/putc.o")
    add_custom_target(boot-ok-rom DEPENDS "${output}/boot.bin")
    add_dependencies(boot-ok-rom llvm-mc lld llvm-objcopy)
    add_custom_target(stack-rom DEPENDS "${output}/stack.bin")
    add_dependencies(stack-rom llvm-mc lld llvm-objcopy)
    add_custom_target(globals-rom DEPENDS "${output}/globals.bin")
    add_dependencies(globals-rom llvm-mc lld llvm-objcopy)
    add_dependencies(boot-ok-sim boot-ok-rom stack-rom globals-rom)
endblock()
