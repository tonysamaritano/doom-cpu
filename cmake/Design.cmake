include_guard(GLOBAL)

function(_doom_cpu_check_name kind name)
    if(NOT "${name}" MATCHES "^[A-Za-z_][A-Za-z0-9_-]*$")
        message(FATAL_ERROR "Invalid ${kind} name '${name}'")
    endif()
endfunction()

function(_doom_cpu_absolute_paths output)
    set(paths "")
    foreach(path IN LISTS ARGN)
        cmake_path(ABSOLUTE_PATH path BASE_DIRECTORY "${CMAKE_CURRENT_LIST_DIR}" NORMALIZE)
        list(APPEND paths "${path}")
    endforeach()
    set(${output} "${paths}" PARENT_SCOPE)
endfunction()

function(doom_cpu_add_rtl_block)
    cmake_parse_arguments(PARSE_ARGV 0 BLOCK "" "NAME" "SOURCES;HEADERS;INCLUDE_DIRS;DEPENDS")
    if(DEFINED BLOCK_UNPARSED_ARGUMENTS OR DEFINED BLOCK_KEYWORDS_MISSING_VALUES)
        message(FATAL_ERROR "Invalid RTL block declaration for '${BLOCK_NAME}'")
    endif()
    _doom_cpu_check_name("RTL block" "${BLOCK_NAME}")
    set(key "DOOM_CPU_RTL_BLOCK.${BLOCK_NAME}")
    get_property(registered GLOBAL PROPERTY "${key}.DEPENDS" SET)
    if(registered)
        message(FATAL_ERROR "RTL block '${BLOCK_NAME}' is already declared")
    endif()
    foreach(field IN ITEMS SOURCES HEADERS INCLUDE_DIRS)
        _doom_cpu_absolute_paths(paths ${BLOCK_${field}})
        set_property(GLOBAL PROPERTY "${key}.${field}" "${paths}")
    endforeach()
    set_property(GLOBAL PROPERTY "${key}.DEPENDS" "${BLOCK_DEPENDS}")
endfunction()

function(doom_cpu_add_design)
    cmake_parse_arguments(
        PARSE_ARGV 0
        DESIGN
        ""
        "NAME;ROOT;TOP;HDL;SIM_TESTS;SIM_VIEWER;SIM_APP;SIM_PROBES"
        "SIM_CACHE"
    )
    if(
        DEFINED DESIGN_UNPARSED_ARGUMENTS
        OR DEFINED DESIGN_KEYWORDS_MISSING_VALUES
        OR "${DESIGN_HDL}" STREQUAL ""
    )
        message(FATAL_ERROR "Invalid design declaration for '${DESIGN_NAME}'")
    endif()
    _doom_cpu_check_name("design" "${DESIGN_NAME}")
    _doom_cpu_check_name("root RTL block" "${DESIGN_ROOT}")
    if(NOT "${DESIGN_TOP}" MATCHES "^[A-Za-z_][A-Za-z0-9_$]*$")
        message(FATAL_ERROR "Invalid top module '${DESIGN_TOP}' for design '${DESIGN_NAME}'")
    endif()
    set(key "DOOM_CPU_DESIGN.${DESIGN_NAME}")
    get_property(registered GLOBAL PROPERTY "${key}.ROOT" SET)
    if(registered)
        message(FATAL_ERROR "Design '${DESIGN_NAME}' is already declared")
    endif()
    foreach(field IN ITEMS ROOT TOP HDL SIM_CACHE)
        set_property(GLOBAL PROPERTY "${key}.${field}" "${DESIGN_${field}}")
    endforeach()
    foreach(field IN ITEMS SIM_TESTS SIM_VIEWER SIM_APP SIM_PROBES)
        _doom_cpu_absolute_paths(path ${DESIGN_${field}})
        set_property(GLOBAL PROPERTY "${key}.${field}" "${path}")
    endforeach()
    set_property(GLOBAL PROPERTY "${key}.MANIFEST" "${CMAKE_CURRENT_LIST_FILE}")
endfunction()

function(doom_cpu_add_design_config)
    cmake_parse_arguments(
        PARSE_ARGV 0
        CONFIG
        ""
        "DESIGN;NAME;ROM_PROFILE"
        "DEFINES;PARAMETERS;DEPENDS"
    )
    if(DEFINED CONFIG_UNPARSED_ARGUMENTS OR DEFINED CONFIG_KEYWORDS_MISSING_VALUES)
        message(FATAL_ERROR "Invalid configuration declaration for '${CONFIG_DESIGN}'")
    endif()
    _doom_cpu_check_name("configuration" "${CONFIG_NAME}")
    set(design_key "DOOM_CPU_DESIGN.${CONFIG_DESIGN}")
    get_property(registered GLOBAL PROPERTY "${design_key}.ROOT" SET)
    if(NOT registered)
        message(FATAL_ERROR "Unknown design '${CONFIG_DESIGN}'")
    endif()
    set(key "${design_key}.CONFIG.${CONFIG_NAME}")
    get_property(registered GLOBAL PROPERTY "${key}.DEFINES" SET)
    if(registered)
        message(
            FATAL_ERROR
            "Configuration '${CONFIG_NAME}' is already declared for '${CONFIG_DESIGN}'"
        )
    endif()
    foreach(define IN LISTS CONFIG_DEFINES)
        if(NOT define MATCHES "^[A-Za-z_][A-Za-z0-9_$]*(=.*)?$")
            message(FATAL_ERROR "Expected NAME or NAME=VALUE for define '${define}'")
        endif()
    endforeach()
    foreach(parameter IN LISTS CONFIG_PARAMETERS)
        if(NOT parameter MATCHES "^[A-Za-z_][A-Za-z0-9_$]*=.+$")
            message(FATAL_ERROR "Expected NAME=VALUE for parameter '${parameter}'")
        endif()
    endforeach()
    if(NOT DEFINED CONFIG_ROM_PROFILE)
        set(CONFIG_ROM_PROFILE "${CONFIG_NAME}")
    endif()
    set_property(GLOBAL APPEND PROPERTY "${design_key}.CONFIGS" "${CONFIG_NAME}")
    set_property(GLOBAL PROPERTY "${key}.ROM_PROFILE" "${CONFIG_ROM_PROFILE}")
    set_property(GLOBAL PROPERTY "${key}.DEPENDS" "${CONFIG_DEPENDS}")
    set_property(GLOBAL PROPERTY "${key}.DEFINES" "${CONFIG_DEFINES}")
    set_property(GLOBAL PROPERTY "${key}.PARAMETERS" "${CONFIG_PARAMETERS}")
endfunction()

function(_doom_cpu_append_rtl_blocks name ancestors output)
    if(name IN_LIST ancestors)
        list(APPEND ancestors "${name}")
        list(JOIN ancestors " -> " cycle)
        message(FATAL_ERROR "Circular RTL block dependency: ${cycle}")
    endif()
    if(name IN_LIST ${output})
        return()
    endif()
    get_property(registered GLOBAL PROPERTY "DOOM_CPU_RTL_BLOCK.${name}.DEPENDS" SET)
    if(NOT registered)
        message(FATAL_ERROR "Unknown RTL block '${name}'")
    endif()
    list(APPEND ancestors "${name}")
    get_property(dependencies GLOBAL PROPERTY "DOOM_CPU_RTL_BLOCK.${name}.DEPENDS")
    foreach(dependency IN LISTS dependencies)
        _doom_cpu_append_rtl_blocks("${dependency}" "${ancestors}" ${output})
    endforeach()
    list(APPEND ${output} "${name}")
    set(${output} "${${output}}" PARENT_SCOPE)
endfunction()

function(doom_cpu_resolve_design design config output)
    set(design_key "DOOM_CPU_DESIGN.${design}")
    get_property(root GLOBAL PROPERTY "${design_key}.ROOT")
    if("${root}" STREQUAL "")
        message(FATAL_ERROR "Unknown design '${design}'")
    endif()
    set(config_key "${design_key}.CONFIG.${config}")
    get_property(registered GLOBAL PROPERTY "${config_key}.DEFINES" SET)
    if(NOT registered)
        message(FATAL_ERROR "Unknown configuration '${config}' for design '${design}'")
    endif()

    set(blocks "")
    get_property(dependencies GLOBAL PROPERTY "${config_key}.DEPENDS")
    foreach(dependency IN LISTS dependencies)
        _doom_cpu_append_rtl_blocks("${dependency}" "" blocks)
    endforeach()
    _doom_cpu_append_rtl_blocks("${root}" "" blocks)
    foreach(field IN ITEMS SOURCES HEADERS INCLUDE_DIRS)
        set(paths "")
        foreach(block IN LISTS blocks)
            get_property(block_paths GLOBAL PROPERTY "DOOM_CPU_RTL_BLOCK.${block}.${field}")
            list(APPEND paths ${block_paths})
        endforeach()
        list(REMOVE_DUPLICATES paths)
        set(${output}_${field} "${paths}" PARENT_SCOPE)
    endforeach()
    foreach(
        field
        IN
        ITEMS TOP HDL MANIFEST SIM_CACHE SIM_TESTS SIM_VIEWER SIM_APP SIM_PROBES
    )
        get_property(value GLOBAL PROPERTY "${design_key}.${field}")
        set(${output}_${field} "${value}" PARENT_SCOPE)
    endforeach()
    foreach(field IN ITEMS DEFINES PARAMETERS ROM_PROFILE)
        get_property(value GLOBAL PROPERTY "${config_key}.${field}")
        set(${output}_${field} "${value}" PARENT_SCOPE)
    endforeach()
endfunction()

# A memory macro is a module whose behavioural array a platform replaces with
# a hard RAM. Logic estimates exclude it and report its storage separately.
function(doom_cpu_add_memory_macro module)
    cmake_parse_arguments(PARSE_ARGV 1 MACRO "" "BLOCK" "")
    if(
        DEFINED MACRO_UNPARSED_ARGUMENTS
        OR DEFINED MACRO_KEYWORDS_MISSING_VALUES
        OR NOT module MATCHES "^[A-Za-z_][A-Za-z0-9_]*$"
    )
        message(FATAL_ERROR "Invalid memory macro declaration for '${module}'")
    endif()
    get_property(sources GLOBAL PROPERTY "DOOM_CPU_RTL_BLOCK.${MACRO_BLOCK}.SOURCES")
    get_property(macros GLOBAL PROPERTY DOOM_CPU_MEMORY_MACROS)
    if(NOT sources OR module IN_LIST macros)
        message(
            FATAL_ERROR
            "Memory macro '${module}' needs one declaration in a declared RTL block"
        )
    endif()
    set_property(GLOBAL APPEND PROPERTY DOOM_CPU_MEMORY_MACROS "${module}")
    set_property(GLOBAL PROPERTY "DOOM_CPU_MEMORY_MACRO.${module}.BLOCK" "${MACRO_BLOCK}")
endfunction()

# List the declared memory macros whose owning blocks a configured design uses.
function(doom_cpu_design_memory_macros design config output)
    doom_cpu_resolve_design("${design}" "${config}" resolved)
    get_property(macros GLOBAL PROPERTY DOOM_CPU_MEMORY_MACROS)
    set(present "")
    foreach(macro IN LISTS macros)
        get_property(block GLOBAL PROPERTY "DOOM_CPU_MEMORY_MACRO.${macro}.BLOCK")
        get_property(sources GLOBAL PROPERTY "DOOM_CPU_RTL_BLOCK.${block}.SOURCES")
        foreach(source IN LISTS sources)
            if(source IN_LIST resolved_SOURCES)
                list(APPEND present "${macro}")
                break()
            endif()
        endforeach()
    endforeach()
    set(${output} "${present}" PARENT_SCOPE)
endfunction()

# Pad cells are modules that a physical platform replaces with cells from its
# bond pad library. Simulation and logic estimates keep the plain modules.
function(doom_cpu_add_pad_cells)
    cmake_parse_arguments(PARSE_ARGV 0 PADS "" "BLOCK" "MODULES")
    get_property(sources GLOBAL PROPERTY "DOOM_CPU_RTL_BLOCK.${PADS_BLOCK}.SOURCES")
    get_property(blocks GLOBAL PROPERTY DOOM_CPU_PAD_CELL_BLOCKS)
    if(
        DEFINED PADS_UNPARSED_ARGUMENTS
        OR DEFINED PADS_KEYWORDS_MISSING_VALUES
        OR NOT sources
        OR NOT PADS_MODULES
        OR PADS_BLOCK IN_LIST blocks
    )
        message(FATAL_ERROR "Pad cells need one declaration in a declared RTL block")
    endif()
    set_property(GLOBAL APPEND PROPERTY DOOM_CPU_PAD_CELL_BLOCKS "${PADS_BLOCK}")
    set_property(GLOBAL PROPERTY "DOOM_CPU_PAD_CELLS.${PADS_BLOCK}.MODULES" "${PADS_MODULES}")
endfunction()

# List the declared pad cell blocks that a configured design uses.
function(doom_cpu_design_pad_cells design config output)
    doom_cpu_resolve_design("${design}" "${config}" resolved)
    get_property(blocks GLOBAL PROPERTY DOOM_CPU_PAD_CELL_BLOCKS)
    set(present "")
    foreach(block IN LISTS blocks)
        get_property(sources GLOBAL PROPERTY "DOOM_CPU_RTL_BLOCK.${block}.SOURCES")
        list(GET sources 0 source)
        if(source IN_LIST resolved_SOURCES)
            list(APPEND present "${block}")
        endif()
    endforeach()
    set(${output} "${present}" PARENT_SCOPE)
endfunction()
