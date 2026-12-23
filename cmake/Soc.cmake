include_guard(GLOBAL)

# The SoC top owns its instance IDs. Every mapped block must be the block
# instantiated by the matching ENABLE parameter.
function(doom_cpu_register_soc_rtl_instances)
    get_property(top_file GLOBAL PROPERTY "DOOM_CPU_RTL_BLOCK.risc_doom_soc.SOURCES")
    if(NOT CMAKE_SCRIPT_MODE_FILE)
        set_property(DIRECTORY APPEND PROPERTY CMAKE_CONFIGURE_DEPENDS "${top_file}")
    endif()
    file(READ "${top_file}" rtl)
    string(REGEX REPLACE "//[^\n]*|/\\*([^*]|\\*+[^*/])*\\*+/" "" rtl "${rtl}")
    string(
        REGEX MATCH "module[ \t\r\n]+risc_doom_soc[ \t\r\n]*#[ \t\r\n]*\\([^;]*\\)[ \t\r\n]*\\("
        header
        "${rtl}"
    )
    string(REGEX MATCHALL "[, \t\r\n][A-Za-z_][A-Za-z0-9_$]*[ \t\r\n]*=" declarations "${header}")
    set(top_parameters "")
    foreach(declaration IN LISTS declarations)
        string(REGEX REPLACE "[ \t\r\n,=]" "" parameter "${declaration}")
        list(APPEND top_parameters "${parameter}")
    endforeach()
    set_property(GLOBAL PROPERTY DOOM_CPU_SOC_TOP_PARAMETERS "${top_parameters}")
    foreach(instance IN LISTS ARGN)
        if(NOT instance MATCHES "^([a-z][a-z0-9_]*)=([A-Za-z_][A-Za-z0-9_-]*)$")
            message(FATAL_ERROR "Expected ID=BLOCK for SoC RTL instance '${instance}'")
        endif()
        set(rtl_instance "${CMAKE_MATCH_1}")
        set(block "${CMAKE_MATCH_2}")
        string(TOUPPER "${rtl_instance}" id)
        if(NOT "ENABLE_${id}" IN_LIST top_parameters)
            message(
                FATAL_ERROR
                "SoC top must expose ENABLE_${id} for RTL instance '${rtl_instance}'"
            )
        endif()
        set_property(GLOBAL PROPERTY "DOOM_CPU_SOC_RTL_INSTANCE.${rtl_instance}.BLOCK" "${block}")
    endforeach()
endfunction()

# Alternate windows can select the same RTL instance in different profiles.
function(doom_cpu_add_mmio_instance name block base size)
    cmake_parse_arguments(PARSE_ARGV 4 MMIO "" "RTL_INSTANCE" "PARAMETERS")
    if(MMIO_UNPARSED_ARGUMENTS OR MMIO_KEYWORDS_MISSING_VALUES)
        message(FATAL_ERROR "Invalid configuration for MMIO instance '${name}'")
    endif()
    if(NOT DEFINED MMIO_RTL_INSTANCE)
        set(MMIO_RTL_INSTANCE "${name}")
    endif()
    if(NOT name MATCHES "^[a-z][a-z0-9_]*$")
        message(FATAL_ERROR "Invalid MMIO instance name '${name}'")
    endif()
    if(NOT MMIO_RTL_INSTANCE MATCHES "^[a-z][a-z0-9_]*$")
        message(FATAL_ERROR "Invalid RTL instance name '${MMIO_RTL_INSTANCE}'")
    endif()
    set(key "DOOM_CPU_MMIO.${name}")
    get_property(known GLOBAL PROPERTY "${key}.BLOCK" SET)
    if(known)
        message(FATAL_ERROR "Duplicate MMIO instance '${name}'")
    endif()
    math(EXPR first "${base}")
    math(EXPR last "${first} + ${size} - 1")
    math(EXPR alignment "(${size} & (${size} - 1)) | (${first} & (${size} - 1))")
    if(size LESS 1 OR first LESS 0 OR last GREATER 4294967295 OR alignment)
        message(FATAL_ERROR "Invalid 32-bit MMIO window for '${name}': ${base} + ${size}")
    endif()
    set_property(GLOBAL PROPERTY "${key}.BLOCK" "${block}")
    set_property(GLOBAL PROPERTY "${key}.RTL_INSTANCE" "${MMIO_RTL_INSTANCE}")
    set_property(GLOBAL PROPERTY "${key}.FIRST" "${first}")
    set_property(GLOBAL PROPERTY "${key}.LAST" "${last}")
    set_property(GLOBAL PROPERTY "${key}.PARAMETERS" "${MMIO_PARAMETERS}")
endfunction()

function(doom_cpu_validate_windows name)
    set(selected "")
    foreach(instance IN LISTS ARGN)
        set(key "DOOM_CPU_MMIO.${instance}")
        get_property(block GLOBAL PROPERTY "${key}.BLOCK")
        if(NOT block)
            message(FATAL_ERROR "Unknown MMIO instance '${instance}'")
        endif()
        get_property(first GLOBAL PROPERTY "${key}.FIRST")
        get_property(last GLOBAL PROPERTY "${key}.LAST")
        foreach(other IN LISTS selected)
            get_property(other_first GLOBAL PROPERTY "DOOM_CPU_MMIO.${other}.FIRST")
            get_property(other_last GLOBAL PROPERTY "DOOM_CPU_MMIO.${other}.LAST")
            if(first LESS_EQUAL other_last AND other_first LESS_EQUAL last)
                message(
                    FATAL_ERROR
                    "Overlapping MMIO windows in '${name}': ${instance} and ${other}"
                )
            endif()
        endforeach()
        list(APPEND selected "${instance}")
    endforeach()
endfunction()

function(doom_cpu_add_soc_config name)
    cmake_parse_arguments(
        PARSE_ARGV 1
        SOC
        "FIRMWARE_ONLY"
        "CORE;STACK_REGION;DATA_REGION;ROM_REGION;BSP"
        "MEMORIES;PERIPHERALS"
    )
    if(NOT SOC_CORE OR SOC_UNPARSED_ARGUMENTS OR SOC_KEYWORDS_MISSING_VALUES)
        message(FATAL_ERROR "Invalid SoC configuration '${name}'")
    endif()
    get_property(blocks GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${SOC_CORE}.BLOCKS")
    if(NOT blocks)
        message(FATAL_ERROR "Unknown SoC core profile '${SOC_CORE}'")
    endif()
    get_property(defines GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${SOC_CORE}.DEFINES")
    set(profile "DOOM_CPU_SOC.${name}")
    # Standalone linker views (bootloader and DDR application) can share
    # one multi-clock design. Only the regular SoC has a generic interpreter.
    if(NOT SOC_FIRMWARE_ONLY)
        set_property(GLOBAL APPEND PROPERTY DOOM_CPU_SOC_PROFILES "${name}")
    endif()
    set_property(GLOBAL PROPERTY "${profile}.CORE" "${SOC_CORE}")
    set_property(GLOBAL PROPERTY "${profile}.BSP" "${SOC_BSP}")
    get_property(core_parameters GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${SOC_CORE}.PARAMETERS")
    list(TRANSFORM core_parameters PREPEND "CORE_" OUTPUT_VARIABLE parameters)
    doom_cpu_validate_windows("${name}" ${SOC_MEMORIES} ${SOC_PERIPHERALS})
    set(selected_rtl_instances "")
    set(symbols "")
    if(SOC_STACK_REGION AND NOT SOC_STACK_REGION IN_LIST SOC_MEMORIES)
        message(FATAL_ERROR "Stack region must be a selected memory in SoC configuration '${name}'")
    endif()
    if(NOT SOC_DATA_REGION)
        set(SOC_DATA_REGION "${SOC_STACK_REGION}")
    elseif(NOT SOC_DATA_REGION IN_LIST SOC_MEMORIES)
        message(FATAL_ERROR "Data region must be a selected memory in '${name}'")
    endif()
    if(SOC_ROM_REGION AND NOT SOC_ROM_REGION IN_LIST SOC_MEMORIES)
        message(FATAL_ERROR "ROM region must be a selected memory in '${name}'")
    endif()
    if(
        SOC_ROM_REGION
        AND (SOC_ROM_REGION STREQUAL SOC_DATA_REGION OR SOC_ROM_REGION STREQUAL SOC_STACK_REGION)
    )
        message(FATAL_ERROR "ROM cannot hold writable data or the stack in '${name}'")
    endif()
    set(regions "MEMORY {\n")
    foreach(instance IN LISTS SOC_MEMORIES SOC_PERIPHERALS)
        set(key "DOOM_CPU_MMIO.${instance}")
        get_property(block GLOBAL PROPERTY "${key}.BLOCK")
        get_property(first GLOBAL PROPERTY "${key}.FIRST")
        get_property(last GLOBAL PROPERTY "${key}.LAST")
        get_property(rtl_instance GLOBAL PROPERTY "${key}.RTL_INSTANCE")
        get_property(rtl_block GLOBAL PROPERTY "DOOM_CPU_SOC_RTL_INSTANCE.${rtl_instance}.BLOCK")
        if(NOT SOC_FIRMWARE_ONLY AND NOT rtl_block)
            message(
                FATAL_ERROR
                "Unsupported RTL instance '${rtl_instance}' selected by '${instance}' in SoC profile '${name}'"
            )
        endif()
        if(NOT SOC_FIRMWARE_ONLY AND NOT block STREQUAL rtl_block)
            message(
                FATAL_ERROR
                "RTL instance '${rtl_instance}' belongs to block '${rtl_block}', but '${instance}' selects '${block}' in SoC profile '${name}'"
            )
        endif()
        if(rtl_instance IN_LIST selected_rtl_instances)
            message(
                FATAL_ERROR
                "Multiple windows select RTL instance '${rtl_instance}' in '${name}'"
            )
        endif()
        list(APPEND selected_rtl_instances "${rtl_instance}")
        list(APPEND blocks "${block}")
        string(TOUPPER "${rtl_instance}" id)
        math(EXPR size "${last} - ${first} + 1")
        set_property(GLOBAL PROPERTY "${profile}.WINDOW.${id}.BASE" "${first}")
        set_property(GLOBAL PROPERTY "${profile}.WINDOW.${id}.SIZE" "${size}")
        list(APPEND symbols "${id}_BASE=${first}" "${id}_SIZE=${size}")
        if(instance STREQUAL SOC_DATA_REGION)
            string(APPEND regions "    SRAM (rw) : ORIGIN = ${first}, LENGTH = ${size}\n")
        elseif(instance STREQUAL SOC_STACK_REGION)
            string(APPEND regions "    STACK (rw) : ORIGIN = ${first}, LENGTH = ${size}\n")
        endif()
        if(instance STREQUAL SOC_STACK_REGION)
            set_property(GLOBAL PROPERTY "${profile}.STACK_SIZE" "${size}")
            list(APPEND symbols "STACK_TOP=${id}_BASE + ${id}_SIZE")
        endif()
        if(instance STREQUAL SOC_ROM_REGION)
            string(APPEND regions "    ROM (rx) : ORIGIN = ${first}, LENGTH = ${size}\n")
            set_property(GLOBAL PROPERTY "${profile}.ROM_BASE" "${first}")
            set_property(GLOBAL PROPERTY "${profile}.ROM_SIZE" "${size}")
        endif()
        math(EXPR mask "0xffffffff ^ (${last} - ${first})")
        list(APPEND parameters "ENABLE_${id}=1" "${id}_BASE=${first}" "${id}_MASK=${mask}")
        get_property(instance_parameters GLOBAL PROPERTY "${key}.PARAMETERS")
        foreach(parameter IN LISTS instance_parameters)
            if(NOT parameter MATCHES "^([A-Z][A-Z0-9_]*)=(.+)$")
                message(
                    FATAL_ERROR
                    "Expected NAME=VALUE for '${instance}' parameter '${parameter}'"
                )
            endif()
            if(CMAKE_MATCH_1 STREQUAL "BASE" OR CMAKE_MATCH_1 STREQUAL "MASK")
                message(
                    FATAL_ERROR
                    "Use the MMIO window to set '${instance}' parameter '${CMAKE_MATCH_1}'"
                )
            endif()
            set_property(GLOBAL PROPERTY "${profile}.${id}_${CMAKE_MATCH_1}" "${CMAKE_MATCH_2}")
            list(APPEND parameters "${id}_${parameter}")
        endforeach()
    endforeach()
    string(APPEND regions "}\n")
    if(SOC_STACK_REGION AND SOC_STACK_REGION STREQUAL SOC_DATA_REGION)
        string(APPEND regions "REGION_ALIAS(\"STACK\", SRAM)\n")
    endif()
    set(asm_symbols "# Generated from the ${name} SoC memory map.\n")
    set(c_symbols
        "/* Generated from the ${name} SoC memory map. */\n#ifndef DOOM_CPU_SOC_H\n#define DOOM_CPU_SOC_H\n"
    )
    foreach(symbol IN LISTS symbols)
        string(REPLACE "=" ", " asm_symbol "${symbol}")
        string(REGEX REPLACE "^([^=]+)=(.*)$" "\\1 (\\2)" c_symbol "${symbol}")
        string(APPEND asm_symbols ".equ ${asm_symbol}\n")
        string(APPEND c_symbols "#define ${c_symbol}\n")
    endforeach()
    string(APPEND c_symbols "#endif\n")
    set_property(GLOBAL PROPERTY "${profile}.INSTANCES" "${selected_rtl_instances}")
    set_property(GLOBAL PROPERTY "${profile}.ASM" "${asm_symbols}")
    set_property(GLOBAL PROPERTY "${profile}.C_HEADER" "${c_symbols}")
    set_property(GLOBAL PROPERTY "${profile}.REGIONS" "${regions}")
    if(SOC_FIRMWARE_ONLY)
        return()
    endif()
    get_property(top_parameters GLOBAL PROPERTY DOOM_CPU_SOC_TOP_PARAMETERS)
    foreach(parameter IN LISTS parameters)
        string(REGEX REPLACE "=.*$" "" parameter_name "${parameter}")
        if(NOT parameter_name IN_LIST top_parameters)
            message(
                FATAL_ERROR
                "Unknown SoC top parameter '${parameter_name}' in SoC profile '${name}'"
            )
        endif()
    endforeach()
    if(parameters)
        list(PREPEND parameters PARAMETERS)
    endif()
    if(defines)
        list(PREPEND defines DEFINES)
    endif()
    doom_cpu_add_design_config(
        DESIGN risc_doom_soc
        NAME "${name}"
        DEPENDS ${blocks} ${defines} ${parameters}
    )
endfunction()
