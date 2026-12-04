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

function(doom_cpu_compile_ir name source output opt)
    set(llc "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llc")
    add_custom_command(
        OUTPUT "${output}/${name}.o"
        COMMAND "${llc}" -mtriple=rd32i-unknown-none-elf -${opt} -verify-machineinstrs
            -filetype=obj "${source}" -o "${output}/${name}.o"
        DEPENDS "${llc}" "${source}"
        VERBATIM
    )
endfunction()

function(doom_cpu_compile_c name source output opt)
    cmake_parse_arguments(PARSE_ARGV 4 C "" "" "OPTIONS;DEPENDS")
    set(clang "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/clang")
    add_custom_command(
        OUTPUT "${output}/${name}.o"
        COMMAND "${clang}" --target=rd32i-unknown-none-elf -ffreestanding -std=c17
            -${opt} -Wall -Wextra -Werror -MD -MF "${output}/${name}.d"
            ${C_OPTIONS} -c "${source}" -o "${output}/${name}.o"
        DEPENDS "${clang}" "${source}" ${C_DEPENDS}
        DEPFILE "${output}/${name}.d"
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

include("${CMAKE_CURRENT_LIST_DIR}/../RD32IBuiltins.cmake")

block()
    set(output "${PROJECT_BINARY_DIR}/targets/boot-ok-sim")
    get_property(profile TARGET boot-ok-sim PROPERTY DOOM_CPU_SIM_CONFIG)
    get_property(symbols GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.ASM")
    get_property(regions GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.REGIONS")
    file(CONFIGURE OUTPUT "${output}/memory.ld" CONTENT "MEMORY {\n@regions@}\n" @ONLY)
    file(CONFIGURE OUTPUT "${output}/soc.inc" CONTENT "@symbols@" @ONLY)
    doom_cpu_assemble_object(uart_tx_byte "${PROJECT_SOURCE_DIR}/firmware/common/uart_tx_byte.S" "${output}")
    doom_cpu_assemble_object(boot "${PROJECT_SOURCE_DIR}/firmware/examples/boot_ok/boot.S" "${output}")
    doom_cpu_assemble_object(stack "${PROJECT_SOURCE_DIR}/firmware/examples/stack/stack.S" "${output}")
    doom_cpu_assemble_object(crt0 "${PROJECT_SOURCE_DIR}/firmware/common/crt0.S" "${output}")
    doom_cpu_assemble_object(globals "${PROJECT_SOURCE_DIR}/firmware/examples/globals/main.S" "${output}")
    set(add_ir "${PROJECT_SOURCE_DIR}/firmware/examples/llvm_add/add.ll")
    doom_cpu_assemble_object(llvm_add "${PROJECT_SOURCE_DIR}/firmware/examples/llvm_add/main.S" "${output}")
    set(call_example "${PROJECT_SOURCE_DIR}/firmware/examples/llvm_calls")
    doom_cpu_assemble_object(call_main "${call_example}/main.S" "${output}")
    set(sum_example "${PROJECT_SOURCE_DIR}/firmware/examples/sram_sum")
    doom_cpu_assemble_object(sum_main "${sum_example}/main.S" "${output}")
    set(varargs_example "${PROJECT_SOURCE_DIR}/firmware/examples/varargs")
    doom_cpu_assemble_object(varargs_main "${varargs_example}/start.S" "${output}")
    foreach(opt IN ITEMS O0 O2)
        foreach(unit IN ITEMS caller callee)
            doom_cpu_compile_c(varargs_${unit}_${opt} "${varargs_example}/${unit}.c" "${output}" ${opt})
        endforeach()
        doom_cpu_link_rom(varargs_${opt} "${output}" "${output}/crt0.o" "${output}/varargs_main.o"
            "${output}/varargs_caller_${opt}.o" "${output}/varargs_callee_${opt}.o" "${output}/uart_tx_byte.o")
        list(APPEND varargs_images "${output}/varargs_${opt}.bin")
        doom_cpu_compile_ir(add_${opt} "${add_ir}" "${output}" ${opt})
        doom_cpu_compile_ir(add_twice_${opt} "${call_example}/add_twice.ll" "${output}" ${opt})
        doom_cpu_link_rom(llvm_calls_${opt} "${output}" "${output}/crt0.o" "${output}/call_main.o"
            "${output}/add_twice_${opt}.o" "${output}/add_${opt}.o" "${output}/uart_tx_byte.o")
        list(APPEND call_images "${output}/llvm_calls_${opt}.bin")
        doom_cpu_compile_ir(sum_ir_${opt} "${sum_example}/sum.ll" "${output}" ${opt})
        doom_cpu_compile_c(sum_c_${opt} "${sum_example}/sum.c" "${output}" ${opt})
        foreach(lang IN ITEMS ir c)
            set(image sram_sum_${lang}_${opt})
            doom_cpu_link_rom(${image} "${output}" "${output}/crt0.o" "${output}/sum_main.o"
                "${output}/sum_${lang}_${opt}.o" "${output}/uart_tx_byte.o")
            list(APPEND sum_images "${output}/${image}.bin")
        endforeach()
    endforeach()
    doom_cpu_link_rom(llvm_add "${output}" "${output}/crt0.o" "${output}/llvm_add.o"
        "${output}/add_O2.o" "${output}/uart_tx_byte.o")
    add_custom_target(varargs-rom DEPENDS ${varargs_images})
    add_dependencies(varargs-rom clang llvm-mc lld llvm-objcopy)
    add_custom_target(llvm-calls-rom DEPENDS ${call_images})
    add_dependencies(llvm-calls-rom llvm-mc lld llvm-objcopy llc)
    add_custom_target(sram-sum-rom DEPENDS ${sum_images})
    add_dependencies(sram-sum-rom llvm-mc lld llvm-objcopy llc clang)
    set(strlen_example "${PROJECT_SOURCE_DIR}/firmware/examples/libc_strlen")
    doom_cpu_assemble_object(strlen_main "${strlen_example}/main.S" "${output}")
    doom_cpu_compile_c(measure "${strlen_example}/measure.c" "${output}" O2
        OPTIONS -fno-builtin-strlen -isystem "${rd32i_libc_include}"
        DEPENDS "${rd32i_libc_include}/string.h")
    doom_cpu_link_rom(libc_strlen "${output}" "${output}/crt0.o" "${output}/strlen_main.o"
        "${output}/measure.o" "${output}/uart_tx_byte.o" "${rd32i_libc_archive}")
    add_custom_target(libc-strlen-rom DEPENDS "${output}/libc_strlen.bin")
    add_dependencies(libc-strlen-rom rd32i-libc llvm-mc lld llvm-objcopy)
    doom_cpu_assemble_object(uart_stdio "${PROJECT_SOURCE_DIR}/firmware/platforms/rd32i-base/stdio.S" "${output}")
    set(hello-world-c_source "${PROJECT_SOURCE_DIR}/firmware/examples/hello-world-c/main.c")
    set(printf-formats_source "${PROJECT_SOURCE_DIR}/tests/firmware/printf_formats.c")
    foreach(image IN ITEMS hello-world-c printf-formats)
        doom_cpu_compile_c(${image}_main "${${image}_source}" "${output}" O2
            OPTIONS -fno-builtin-printf -isystem "${rd32i_libc_include}"
            DEPENDS "${rd32i_libc_include}/stdio.h")
        doom_cpu_link_rom(${image} "${output}" "${output}/crt0.o" "${output}/${image}_main.o"
            "${output}/uart_stdio.o" "${output}/uart_tx_byte.o" "${rd32i_libc_archive}" "${rd32i_builtins_archive}")
    endforeach()
    add_custom_target(hello-world-c DEPENDS "${output}/hello-world-c.bin")
    add_custom_target(printf-formats-rom DEPENDS "${output}/printf-formats.bin")
    add_dependencies(printf-formats-rom rd32i-libc rd32i-builtins llvm-mc lld llvm-objcopy)
    add_dependencies(hello-world-c rd32i-libc rd32i-builtins llvm-mc lld llvm-objcopy)
    doom_cpu_link_rom(globals "${output}" "${output}/crt0.o" "${output}/globals.o" "${output}/uart_tx_byte.o")
    doom_cpu_link_rom(boot "${output}" "${output}/boot.o" "${output}/uart_tx_byte.o")
    doom_cpu_link_rom(stack "${output}" "${output}/stack.o" "${output}/uart_tx_byte.o")
    add_custom_target(boot-ok-rom DEPENDS "${output}/boot.bin")
    add_dependencies(boot-ok-rom llvm-mc lld llvm-objcopy)
    add_custom_target(stack-rom DEPENDS "${output}/stack.bin")
    add_dependencies(stack-rom llvm-mc lld llvm-objcopy)
    add_custom_target(globals-rom DEPENDS "${output}/globals.bin")
    add_dependencies(globals-rom llvm-mc lld llvm-objcopy)
    add_custom_target(llvm-add-rom DEPENDS "${output}/llvm_add.bin")
    add_dependencies(llvm-add-rom llvm-mc lld llvm-objcopy llc)
    add_dependencies(boot-ok-sim boot-ok-rom stack-rom globals-rom llvm-add-rom llvm-calls-rom sram-sum-rom libc-strlen-rom varargs-rom hello-world-c printf-formats-rom)
endblock()
