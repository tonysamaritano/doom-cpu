include_guard(GLOBAL)

function(doom_cpu_add_platform name manifest)
    cmake_parse_arguments(PARSE_ARGV 2 PLATFORM "ESTIMATE_ONLY" "FALLBACK_SOURCE_DIR" "")
    cmake_path(ABSOLUTE_PATH manifest BASE_DIRECTORY "${CMAKE_CURRENT_SOURCE_DIR}" NORMALIZE)
    if(PLATFORM_ESTIMATE_ONLY)
        if(NOT EXISTS "${manifest}")
            message(FATAL_ERROR "Missing synthesis estimate recipe '${manifest}'")
        endif()
        set_property(GLOBAL PROPERTY "DOOM_CPU_PLATFORM.${name}.ESTIMATE_RECIPE" "${manifest}")
        return()
    endif()

    string(TOUPPER "${name}" platform)
    set(prefix "DOOM_CPU_${platform}")
    set(cache_dir "${DOOM_CPU_DOWNLOAD_DIR}/${name}")
    set(${prefix}_SOURCE_DIR "" CACHE PATH "Local mirror of the ${name} platform data")
    set(source_dir "${${prefix}_SOURCE_DIR}")
    if(NOT source_dir)
        set(source_dir "${PLATFORM_FALLBACK_SOURCE_DIR}")
    endif()
    include("${manifest}")

    set(assets "")
    foreach(role IN LISTS platform_asset_roles)
        set(path "${cache_dir}/${platform_asset_${role}_path}")
        set(${prefix}_${role} "${path}" PARENT_SCOPE)
        list(APPEND assets "${path}")
    endforeach()
    set(lefs "")
    foreach(role IN LISTS platform_asset_lef_roles)
        list(APPEND lefs "${cache_dir}/${platform_asset_${role}_path}")
    endforeach()
    set(${prefix}_LEFS "${lefs}" PARENT_SCOPE)
    set(${prefix}_ASSETS "${assets}" PARENT_SCOPE)

    if(NOT TARGET "${name}_platform")
        # Re-verify cached bytes whenever a dependent target is requested.
        add_custom_target(
            "${name}_platform"
            COMMAND
                "${CMAKE_COMMAND}" "-DASSET_MANIFEST=${manifest}" "-DASSET_CACHE_DIR=${cache_dir}"
                "-DASSET_SOURCE_DIR=${source_dir}" -P
                "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/AcquireAssets.cmake"
            BYPRODUCTS ${assets}
            COMMENT "Preparing ${name} platform data"
            VERBATIM
        )
    endif()
endfunction()

# Bind a declared memory macro to a platform's hard RAM. Mapped synthesis on
# that platform applies the binding to every design that uses the macro.
function(doom_cpu_bind_memory_macro platform module)
    cmake_parse_arguments(PARSE_ARGV 2 BIND "" "MAP;LIBERTY;LEF" "")
    get_property(macros GLOBAL PROPERTY DOOM_CPU_MEMORY_MACROS)
    set(key "DOOM_CPU_PLATFORM.${platform}.MEMORY_MACRO.${module}")
    get_property(bound GLOBAL PROPERTY "${key}.MAP" SET)
    if(
        DEFINED BIND_UNPARSED_ARGUMENTS
        OR DEFINED BIND_KEYWORDS_MISSING_VALUES
        OR NOT BIND_MAP
        OR NOT BIND_LIBERTY
        OR NOT BIND_LEF
        OR NOT EXISTS "${BIND_MAP}"
        OR NOT module IN_LIST macros
        OR bound
    )
        message(FATAL_ERROR "Invalid ${platform} binding for memory macro '${module}'")
    endif()
    foreach(field IN ITEMS MAP LIBERTY LEF)
        set_property(GLOBAL PROPERTY "${key}.${field}" "${BIND_${field}}")
    endforeach()
endfunction()

# Bind a declared pad cell block to a platform's bond pad library. Mapped
# synthesis replaces the block's modules and keeps the pad cells as instances.
function(doom_cpu_bind_pad_cells platform block)
    cmake_parse_arguments(PARSE_ARGV 2 BIND "" "MAP;LIBERTY;LEF" "")
    get_property(blocks GLOBAL PROPERTY DOOM_CPU_PAD_CELL_BLOCKS)
    set(key "DOOM_CPU_PLATFORM.${platform}.PAD_CELLS.${block}")
    get_property(bound GLOBAL PROPERTY "${key}.MAP" SET)
    if(
        DEFINED BIND_UNPARSED_ARGUMENTS
        OR DEFINED BIND_KEYWORDS_MISSING_VALUES
        OR NOT BIND_MAP
        OR NOT BIND_LIBERTY
        OR NOT BIND_LEF
        OR NOT EXISTS "${BIND_MAP}"
        OR NOT block IN_LIST blocks
        OR bound
    )
        message(FATAL_ERROR "Invalid ${platform} binding for pad cells '${block}'")
    endif()
    foreach(field IN ITEMS MAP LIBERTY LEF)
        set_property(GLOBAL PROPERTY "${key}.${field}" "${BIND_${field}}")
    endforeach()
endfunction()
