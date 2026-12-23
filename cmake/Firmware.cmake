include_guard(GLOBAL)

function(doom_cpu_assemble_object name source output mc_option)
    set(assembler "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-mc")
    set(include_args "-I" "${output}")
    foreach(header IN LISTS ARGN)
        cmake_path(GET header PARENT_PATH include_dir)
        list(APPEND include_args "-I" "${include_dir}")
    endforeach()
    add_custom_command(
        OUTPUT "${output}/${name}.o"
        COMMAND
            "${assembler}" --triple=rd32i ${mc_option} --filetype=obj ${include_args} "${source}" -o
            "${output}/${name}.o"
        DEPENDS "${assembler}" "${source}" "${output}/soc.inc" ${ARGN}
        VERBATIM
    )
endfunction()

function(
    doom_cpu_compile_ir
    name
    source
    output
    opt
    mc_option
)
    set(llc "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llc")
    add_custom_command(
        OUTPUT "${output}/${name}.o"
        COMMAND
            "${llc}" -mtriple=rd32i-unknown-none-elf ${mc_option} -${opt} -verify-machineinstrs
            -filetype=obj "${source}" -o "${output}/${name}.o"
        DEPENDS "${llc}" "${source}"
        VERBATIM
    )
endfunction()

function(doom_cpu_compile_source name source output opt)
    cmake_parse_arguments(PARSE_ARGV 4 C "" "" "OPTIONS;DEPENDS")
    if(source MATCHES "[.]cpp$")
        set(language_options -std=gnu++17 -fno-exceptions -fno-rtti -nostdinc++)
    else()
        set(language_options -std=c17)
    endif()
    set(clang "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/clang")
    add_custom_command(
        OUTPUT "${output}/${name}.o"
        COMMAND
            "${clang}" --target=rd32i-unknown-none-elf -ffreestanding ${language_options} -${opt}
            -Wall -Wextra -Werror -MD -MF "${output}/${name}.d" ${C_OPTIONS} -c "${source}" -o
            "${output}/${name}.o"
        DEPENDS "${clang}" "${source}" ${C_DEPENDS}
        DEPFILE "${output}/${name}.d"
        VERBATIM
    )
endfunction()

function(doom_cpu_archive_objects archive manifest)
    set(ar "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-ar")
    add_custom_command(
        OUTPUT "${archive}"
        COMMAND "${CMAKE_COMMAND}" -E rm -f "${archive}.tmp"
        COMMAND "${ar}" rcs "${archive}.tmp" ${ARGN}
        COMMAND "${CMAKE_COMMAND}" -E rename "${archive}.tmp" "${archive}"
        DEPENDS ${ARGN} "${ar}" "${manifest}"
        VERBATIM
    )
endfunction()

# Compile a host C library's sources for the firmware ABI using the pinned Clang.
function(doom_cpu_add_firmware_library library arch)
    get_property(march GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${arch}.MARCH")
    get_target_property(directory ${library} SOURCE_DIR)
    get_target_property(sources ${library} SOURCES)
    get_target_property(includes ${library} INTERFACE_INCLUDE_DIRECTORIES)
    set(options "")
    foreach(path IN LISTS includes)
        list(APPEND options "-I${path}")
    endforeach()
    set(output "${PROJECT_BINARY_DIR}/targets/${arch}-${library}")
    file(MAKE_DIRECTORY "${output}")
    set(objects "")
    foreach(source IN LISTS sources)
        cmake_path(ABSOLUTE_PATH source BASE_DIRECTORY "${directory}" NORMALIZE)
        cmake_path(GET source FILENAME filename)
        list(LENGTH objects index)
        doom_cpu_compile_source(
            "${index}-${filename}"
            "${source}"
            "${output}"
            O2
            OPTIONS "-march=${march}" ${options}
        )
        list(APPEND objects "${output}/${index}-${filename}.o")
    endforeach()
    set(archive "${output}/lib${library}.a")
    doom_cpu_archive_objects("${archive}" "${directory}/CMakeLists.txt" ${objects})
    add_custom_target(${arch}-${library} DEPENDS "${archive}")
    add_dependencies(${arch}-${library} clang llvm-archive-tools)
    set_property(TARGET ${arch}-${library} PROPERTY DOOM_CPU_ARCHIVE "${archive}")
    set_property(TARGET ${arch}-${library} PROPERTY DOOM_CPU_C_OPTIONS "${options}")
endfunction()

function(doom_cpu_link_rom name output script)
    cmake_parse_arguments(PARSE_ARGV 3 LINK "" "" "INPUTS;OPTIONS;SECTIONS")
    set(tools "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin")
    set(sections "")
    foreach(section IN ITEMS .text .rodata .data ${LINK_SECTIONS})
        list(APPEND sections "--only-section=${section}")
    endforeach()
    # Apply --defsym before the script evaluates defaults and derived symbols.
    add_custom_command(
        OUTPUT "${output}/${name}.elf"
        COMMAND
            "${tools}/lld" -flavor gnu -L "${output}" ${LINK_OPTIONS} -T "${script}"
            --print-memory-usage ${LINK_INPUTS} -o "${output}/${name}.elf"
        DEPENDS "${tools}/lld" "${script}" "${output}/memory.ld" ${LINK_INPUTS}
        VERBATIM
    )
    add_custom_command(
        OUTPUT "${output}/${name}.bin"
        COMMAND
            "${tools}/llvm-objcopy" ${sections} -O binary "${output}/${name}.elf"
            "${output}/${name}.bin"
        DEPENDS "${output}/${name}.elf" "${tools}/llvm-objcopy"
        VERBATIM
    )
endfunction()

function(doom_cpu_add_firmware_image target)
    cmake_parse_arguments(
        PARSE_ARGV 1
        IMAGE
        "BOOT_COMPAT"
        "PROFILE;IMAGE;STARTUP;CONSOLE;OPTIMIZATION;TEST_CASE;EXPECTED_LINE;EXPECTED_SHA256;LINKER_SCRIPT"
        "SOURCES;LIBRARIES;ASM_INCLUDES;C_OPTIONS;C_HEADERS;LINK_OPTIONS;ROM_SECTIONS"
    )
    if(
        DEFINED IMAGE_UNPARSED_ARGUMENTS
        OR DEFINED IMAGE_KEYWORDS_MISSING_VALUES
        OR NOT IMAGE_PROFILE
        OR NOT IMAGE_SOURCES
        OR NOT IMAGE_STARTUP MATCHES "^(OWN|CRT0)$"
    )
        message(FATAL_ERROR "Invalid firmware image declaration for '${target}'")
    endif()
    get_property(asm_symbols GLOBAL PROPERTY "DOOM_CPU_SOC.${IMAGE_PROFILE}.ASM")
    get_property(c_symbols GLOBAL PROPERTY "DOOM_CPU_SOC.${IMAGE_PROFILE}.C_HEADER")
    get_property(regions GLOBAL PROPERTY "DOOM_CPU_SOC.${IMAGE_PROFILE}.REGIONS")
    get_property(rom_size GLOBAL PROPERTY "DOOM_CPU_SOC.${IMAGE_PROFILE}.ROM_SIZE")
    get_property(stack_size GLOBAL PROPERTY "DOOM_CPU_SOC.${IMAGE_PROFILE}.STACK_SIZE")
    if(NOT rom_size OR NOT stack_size)
        message(
            FATAL_ERROR
            "Firmware image '${target}' needs ROM and SRAM from SoC profile '${IMAGE_PROFILE}'"
        )
    endif()
    if(NOT IMAGE_IMAGE)
        set(IMAGE_IMAGE "${target}")
    endif()
    if(NOT IMAGE_OPTIMIZATION)
        set(IMAGE_OPTIMIZATION O2)
    endif()
    set(output "${PROJECT_BINARY_DIR}/targets/${target}")
    file(CONFIGURE OUTPUT "${output}/memory.ld" CONTENT "MEMORY {\n@regions@}\n" @ONLY)
    file(CONFIGURE OUTPUT "${output}/soc.inc" CONTENT "@asm_symbols@" @ONLY)
    file(CONFIGURE OUTPUT "${output}/soc.h" CONTENT "@c_symbols@" @ONLY)

    set(sources "")
    if(IMAGE_STARTUP STREQUAL "CRT0")
        list(APPEND sources "${PROJECT_SOURCE_DIR}/firmware/runtime/crt0.S")
    endif()
    list(APPEND sources ${IMAGE_SOURCES})
    get_property(arch GLOBAL PROPERTY "DOOM_CPU_SOC.${IMAGE_PROFILE}.CORE")
    get_property(features GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${arch}.MATTR")
    get_property(march GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${arch}.MARCH")
    set(mc_option "")
    if(features)
        set(mc_option "-mattr=${features}")
    endif()
    list(APPEND IMAGE_C_OPTIONS "-march=${march}" "-I${output}")
    get_property(bsp GLOBAL PROPERTY "DOOM_CPU_SOC.${IMAGE_PROFILE}.BSP")
    if(NOT bsp)
        set(bsp "${IMAGE_PROFILE}")
    endif()
    set(platform "${PROJECT_SOURCE_DIR}/firmware/platforms/${bsp}")
    get_property(instances GLOBAL PROPERTY "DOOM_CPU_SOC.${IMAGE_PROFILE}.INSTANCES")
    set(platform_headers "")
    if("tp0" IN_LIST instances)
        set(tp_platform "${PROJECT_SOURCE_DIR}/firmware/platforms/tp0")
        list(APPEND sources "${tp_platform}/texel_pipeline.c")
        list(APPEND IMAGE_C_OPTIONS "-I${tp_platform}" "-I${DOOM_CPU_TEXEL_PIPELINE_REG_DIR}")
        list(APPEND platform_headers "${DOOM_CPU_TEXEL_PIPELINE_REG_DIR}/texel_pipeline_regs.h")
    endif()
    if(IMAGE_CONSOLE STREQUAL "STDIO")
        list(APPEND sources "${platform}/stdio.S")
    elseif(IMAGE_CONSOLE STREQUAL "UART_STDIO")
        list(APPEND sources "${platform}/stdio.S" "${platform}/uart_tx_byte.S")
    elseif(IMAGE_CONSOLE STREQUAL "UART_TX")
        list(APPEND sources "${platform}/uart_tx_byte.S")
    elseif(DEFINED IMAGE_CONSOLE)
        message(FATAL_ERROR "Unknown console '${IMAGE_CONSOLE}' for firmware image '${target}'")
    endif()

    set(libraries "")
    set(tool_targets lld llvm-objcopy)
    foreach(library IN LISTS IMAGE_LIBRARIES)
        if(library STREQUAL "libc")
            list(APPEND libraries "${rd32i_libc_archive}")
            list(APPEND tool_targets rd32i-libc)
            list(APPEND IMAGE_C_OPTIONS -isystem "${rd32i_libc_include}")
        elseif(library STREQUAL "builtins")
            list(APPEND libraries "${rd32i_builtins_archive}")
            list(APPEND tool_targets rd32i-builtins)
        elseif(TARGET "${arch}-${library}")
            get_target_property(archive "${arch}-${library}" DOOM_CPU_ARCHIVE)
            if(NOT archive)
                message(FATAL_ERROR "'${library}' is not a registered firmware library")
            endif()
            get_target_property(options "${arch}-${library}" DOOM_CPU_C_OPTIONS)
            list(APPEND libraries "${archive}")
            list(APPEND tool_targets "${arch}-${library}")
            list(APPEND IMAGE_C_OPTIONS ${options})
        else()
            message(FATAL_ERROR "Unknown library '${library}' for firmware image '${target}'")
        endif()
    endforeach()
    set(c_headers ${platform_headers})
    foreach(header IN LISTS IMAGE_C_HEADERS)
        list(APPEND c_headers "${rd32i_libc_include}/${header}")
    endforeach()
    set(asm_includes "")
    foreach(header IN LISTS IMAGE_ASM_INCLUDES)
        cmake_path(ABSOLUTE_PATH header BASE_DIRECTORY "${CMAKE_CURRENT_LIST_DIR}" NORMALIZE)
        list(APPEND asm_includes "${header}")
    endforeach()
    set(objects "")
    foreach(source IN LISTS sources)
        cmake_path(ABSOLUTE_PATH source BASE_DIRECTORY "${CMAKE_CURRENT_LIST_DIR}" NORMALIZE)
        cmake_path(GET source EXTENSION LAST_ONLY extension)
        cmake_path(GET source FILENAME filename)
        list(LENGTH objects index)
        set(object "${index}-${filename}")
        if(extension STREQUAL ".S")
            doom_cpu_assemble_object(
                "${object}"
                "${source}"
                "${output}"
                "${mc_option}"
                ${asm_includes}
            )
            list(APPEND tool_targets llvm-mc)
        elseif(extension STREQUAL ".c")
            doom_cpu_compile_source(
                "${object}"
                "${source}"
                "${output}"
                "${IMAGE_OPTIMIZATION}"
                OPTIONS ${IMAGE_C_OPTIONS}
                DEPENDS ${c_headers}
            )
            list(APPEND tool_targets clang)
        elseif(extension STREQUAL ".ll")
            doom_cpu_compile_ir(
                "${object}"
                "${source}"
                "${output}"
                "${IMAGE_OPTIMIZATION}"
                "${mc_option}"
            )
            list(APPEND tool_targets llc)
        else()
            message(FATAL_ERROR "Unsupported source '${source}' for firmware image '${target}'")
        endif()
        list(APPEND objects "${output}/${object}.o")
    endforeach()

    set(rom "${output}/${IMAGE_IMAGE}.bin")
    if(NOT IMAGE_LINKER_SCRIPT)
        set(IMAGE_LINKER_SCRIPT "${PROJECT_SOURCE_DIR}/firmware/runtime/rom.ld")
    endif()
    doom_cpu_link_rom(
        "${IMAGE_IMAGE}"
        "${output}"
        "${IMAGE_LINKER_SCRIPT}"
        INPUTS ${objects} ${libraries}
        OPTIONS ${IMAGE_LINK_OPTIONS}
        SECTIONS ${IMAGE_ROM_SECTIONS}
    )
    add_custom_target(${target} DEPENDS "${rom}")
    set_target_properties(
        ${target}
        PROPERTIES
            DOOM_CPU_FIRMWARE_PROFILE "${IMAGE_PROFILE}"
            DOOM_CPU_FIRMWARE_MARCH "${march}"
            DOOM_CPU_FIRMWARE_MATTR "${features}"
            DOOM_CPU_FIRMWARE_ROM "${rom}"
            DOOM_CPU_FIRMWARE_ELF "${output}/${IMAGE_IMAGE}.elf"
    )
    list(REMOVE_DUPLICATES tool_targets)
    add_dependencies(${target} ${tool_targets})

    if(IMAGE_BOOT_COMPAT)
        set(legacy "${PROJECT_BINARY_DIR}/targets/boot-ok-sim/${IMAGE_IMAGE}")
        add_custom_command(
            OUTPUT "${legacy}.bin" "${legacy}.elf"
            COMMAND "${CMAKE_COMMAND}" -E make_directory "${PROJECT_BINARY_DIR}/targets/boot-ok-sim"
            COMMAND "${CMAKE_COMMAND}" -E copy_if_different "${rom}" "${legacy}.bin"
            COMMAND
                "${CMAKE_COMMAND}" -E copy_if_different "${output}/${IMAGE_IMAGE}.elf"
                "${legacy}.elf"
            DEPENDS "${rom}" "${output}/${IMAGE_IMAGE}.elf"
            VERBATIM
        )
        set_property(
            GLOBAL
            APPEND
            PROPERTY DOOM_CPU_BOOT_COMPAT_IMAGES "${legacy}.bin" "${legacy}.elf"
        )
        set_property(GLOBAL APPEND PROPERTY DOOM_CPU_BOOT_COMPAT_TARGETS "${target}")
    endif()

    if(BUILD_TESTING AND DEFINED IMAGE_TEST_CASE)
        doom_cpu_add_firmware_case(
            "${target}"
            "${rom}"
            "${IMAGE_PROFILE}"
            "${IMAGE_TEST_CASE}"
            "${IMAGE_EXPECTED_LINE}"
            "${IMAGE_EXPECTED_SHA256}"
        )
    endif()
endfunction()
