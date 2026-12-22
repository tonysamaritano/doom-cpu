include_guard(GLOBAL)

function(doom_cpu_add_core_extension name)
    cmake_parse_arguments(PARSE_ARGV 1 EXT "" "MATTR;DEFINE;INTERPRETER_FIELD" "BLOCKS")
    if(
        NOT EXT_MATTR MATCHES "^[a-z][a-z0-9]*$"
        OR NOT EXT_DEFINE MATCHES "^[A-Z][A-Z0-9_]*$"
        OR (DEFINED EXT_INTERPRETER_FIELD AND NOT EXT_INTERPRETER_FIELD MATCHES "^[a-z][a-z0-9_]*$")
        OR NOT EXT_BLOCKS
        OR EXT_UNPARSED_ARGUMENTS
        OR EXT_KEYWORDS_MISSING_VALUES
    )
        message(FATAL_ERROR "Invalid core extension '${name}'")
    endif()
    _doom_cpu_check_name("core extension" "${name}")
    get_property(extensions GLOBAL PROPERTY DOOM_CPU_CORE_EXTENSIONS)
    foreach(other IN LISTS extensions)
        get_property(mattr GLOBAL PROPERTY "DOOM_CPU_CORE_EXTENSION.${other}.MATTR")
        get_property(define GLOBAL PROPERTY "DOOM_CPU_CORE_EXTENSION.${other}.DEFINE")
        if(name STREQUAL other OR EXT_MATTR STREQUAL mattr OR EXT_DEFINE STREQUAL define)
            message(FATAL_ERROR "Core extension '${name}' conflicts with '${other}'")
        endif()
    endforeach()
    set(blocks "")
    foreach(block IN LISTS EXT_BLOCKS)
        _doom_cpu_append_rtl_blocks("${block}" "" blocks)
    endforeach()
    set_property(GLOBAL APPEND PROPERTY DOOM_CPU_CORE_EXTENSIONS "${name}")
    foreach(field IN ITEMS MATTR DEFINE BLOCKS INTERPRETER_FIELD)
        set_property(GLOBAL PROPERTY "DOOM_CPU_CORE_EXTENSION.${name}.${field}" "${EXT_${field}}")
    endforeach()
endfunction()

# Numeric values retain their literal RTL value. Named values use their
# zero-based position in VALUES.
function(doom_cpu_add_core_microarch name)
    cmake_parse_arguments(PARSE_ARGV 1 KNOB "" "DEFINE;DEFAULT" "VALUES;BLOCKS;REQUIRES")
    if(
        NOT name MATCHES "^[a-z][a-z0-9_]*$"
        OR NOT KNOB_DEFINE MATCHES "^[A-Z][A-Z0-9_]*$"
        OR NOT KNOB_DEFAULT IN_LIST KNOB_VALUES
        OR KNOB_UNPARSED_ARGUMENTS
        OR KNOB_KEYWORDS_MISSING_VALUES
    )
        message(FATAL_ERROR "Invalid core microarchitecture knob '${name}'")
    endif()
    get_property(knobs GLOBAL PROPERTY DOOM_CPU_CORE_MICROARCH)
    foreach(other IN LISTS knobs)
        get_property(define GLOBAL PROPERTY "DOOM_CPU_CORE_MICROARCH.${other}.DEFINE")
        if(name STREQUAL other OR KNOB_DEFINE STREQUAL define)
            message(FATAL_ERROR "Core microarchitecture knob '${name}' conflicts with '${other}'")
        endif()
    endforeach()

    set(key "DOOM_CPU_CORE_MICROARCH.${name}")
    set(seen "")
    foreach(value IN LISTS KNOB_VALUES)
        if(NOT value MATCHES "^([a-z][a-z0-9-]*|0|[1-9][0-9]*)$" OR value IN_LIST seen)
            message(
                FATAL_ERROR
                "Invalid or duplicate value '${value}' for microarchitecture knob '${name}'"
            )
        endif()
        list(APPEND seen "${value}")
    endforeach()
    set(named_values "${KNOB_VALUES}")
    list(FILTER named_values INCLUDE REGEX "^[a-z]")
    if(named_values AND NOT named_values STREQUAL KNOB_VALUES)
        message(FATAL_ERROR "Microarchitecture knob '${name}' mixes named and numeric values")
    endif()
    foreach(binding IN LISTS KNOB_BLOCKS)
        if(NOT binding MATCHES "^([^=]+)=([^=]+)$" OR NOT CMAKE_MATCH_1 IN_LIST KNOB_VALUES)
            message(
                FATAL_ERROR
                "Invalid RTL block binding '${binding}' for microarchitecture knob '${name}'"
            )
        endif()
        set(value "${CMAKE_MATCH_1}")
        set(block "${CMAKE_MATCH_2}")
        _doom_cpu_append_rtl_blocks("${block}" "" resolved_blocks)
        set_property(GLOBAL APPEND PROPERTY "${key}.BLOCKS.${value}" "${block}")
    endforeach()
    foreach(requirement IN LISTS KNOB_REQUIRES)
        if(NOT requirement MATCHES "^([a-z][a-z0-9_]*)=([^=]+)$" OR NOT CMAKE_MATCH_1 IN_LIST knobs)
            message(
                FATAL_ERROR
                "Invalid prerequisite '${requirement}' for microarchitecture knob '${name}'"
            )
        endif()
        set(required_value "${CMAKE_MATCH_2}")
        get_property(values GLOBAL PROPERTY "DOOM_CPU_CORE_MICROARCH.${CMAKE_MATCH_1}.VALUES")
        if(NOT required_value IN_LIST values)
            message(
                FATAL_ERROR
                "Invalid prerequisite '${requirement}' for microarchitecture knob '${name}'"
            )
        endif()
    endforeach()
    set_property(GLOBAL APPEND PROPERTY DOOM_CPU_CORE_MICROARCH "${name}")
    foreach(field IN ITEMS DEFINE DEFAULT VALUES REQUIRES)
        set_property(GLOBAL PROPERTY "${key}.${field}" "${KNOB_${field}}")
    endforeach()
endfunction()

function(_doom_cpu_resolve_core_microarch profile selections blocks)
    get_property(knobs GLOBAL PROPERTY DOOM_CPU_CORE_MICROARCH)
    foreach(selection IN LISTS selections)
        if(NOT selection MATCHES "^([a-z][a-z0-9_]*)=([^=]+)$")
            message(FATAL_ERROR "Expected KNOB=VALUE in core profile '${profile}': '${selection}'")
        endif()
        set(knob "${CMAKE_MATCH_1}")
        set(value "${CMAKE_MATCH_2}")
        if(NOT knob IN_LIST knobs)
            message(
                FATAL_ERROR
                "Core profile '${profile}' selects unknown microarchitecture knob '${knob}'"
            )
        endif()
        if(DEFINED selected_${knob})
            message(
                FATAL_ERROR
                "Core profile '${profile}' selects microarchitecture knob '${knob}' more than once"
            )
        endif()
        get_property(values GLOBAL PROPERTY "DOOM_CPU_CORE_MICROARCH.${knob}.VALUES")
        if(NOT value IN_LIST values)
            message(
                FATAL_ERROR
                "Core profile '${profile}' selects illegal microarchitecture value '${selection}'"
            )
        endif()
        set(selected_${knob} "${value}")
    endforeach()
    set(resolved_blocks "")
    foreach(block IN LISTS blocks)
        _doom_cpu_append_rtl_blocks("${block}" "" resolved_blocks)
    endforeach()
    foreach(knob IN LISTS knobs)
        if(NOT DEFINED selected_${knob})
            get_property(selected_${knob} GLOBAL PROPERTY "DOOM_CPU_CORE_MICROARCH.${knob}.DEFAULT")
        endif()
    endforeach()

    set(defines "")
    set(resolved "")
    foreach(knob IN LISTS knobs)
        set(key "DOOM_CPU_CORE_MICROARCH.${knob}")
        set(value "${selected_${knob}}")
        get_property(required_blocks GLOBAL PROPERTY "${key}.BLOCKS.${value}")
        foreach(block IN LISTS required_blocks)
            if(NOT block IN_LIST resolved_blocks)
                message(
                    FATAL_ERROR
                    "Core profile '${profile}' selects '${knob}=${value}' but requires RTL block '${block}'"
                )
            endif()
        endforeach()
        get_property(default GLOBAL PROPERTY "${key}.DEFAULT")
        # REQUIRES applies when a profile selects a non-default mode.
        if(NOT value STREQUAL default)
            get_property(requirements GLOBAL PROPERTY "${key}.REQUIRES")
            foreach(requirement IN LISTS requirements)
                string(REPLACE "=" ";" pair "${requirement}")
                list(GET pair 0 dependency)
                list(GET pair 1 required_value)
                if(NOT selected_${dependency} STREQUAL required_value)
                    message(
                        FATAL_ERROR
                        "Core profile '${profile}' selects '${knob}=${value}' but requires '${requirement}'"
                    )
                endif()
            endforeach()
        endif()
        if(value MATCHES "^[0-9]")
            set(number "${value}")
        else()
            get_property(values GLOBAL PROPERTY "${key}.VALUES")
            list(FIND values "${value}" number)
        endif()
        get_property(define GLOBAL PROPERTY "${key}.DEFINE")
        list(APPEND defines "${define}=${number}")
        list(APPEND resolved "${knob}=${value}")
    endforeach()
    set(microarch_defines "${defines}" PARENT_SCOPE)
    set(microarch_values "${resolved}" PARENT_SCOPE)
endfunction()

function(_doom_cpu_check_core_features name mattr defines blocks)
    # LLVM uses the last toggle for each feature.
    string(REPLACE "," ";" toggles "${mattr}")
    set(enabled "")
    foreach(toggle IN LISTS toggles)
        string(SUBSTRING "${toggle}" 1 -1 feature)
        list(REMOVE_ITEM enabled "${feature}")
        if(toggle MATCHES "^[+]")
            list(APPEND enabled "${feature}")
        endif()
    endforeach()
    list(TRANSFORM defines REPLACE "=.*$" "")
    set(resolved_blocks "")
    foreach(block IN LISTS blocks)
        _doom_cpu_append_rtl_blocks("${block}" "" resolved_blocks)
    endforeach()
    get_property(extensions GLOBAL PROPERTY DOOM_CPU_CORE_EXTENSIONS)
    foreach(extension IN LISTS extensions)
        set(key "DOOM_CPU_CORE_EXTENSION.${extension}")
        get_property(feature GLOBAL PROPERTY "${key}.MATTR")
        get_property(define GLOBAL PROPERTY "${key}.DEFINE")
        get_property(required_blocks GLOBAL PROPERTY "${key}.BLOCKS")
        if(feature IN_LIST enabled)
            if(NOT define IN_LIST defines)
                message(
                    FATAL_ERROR
                    "SoC core profile '${name}' enables +${feature} but requires RTL define '${define}'"
                )
            endif()
            foreach(block IN LISTS required_blocks)
                if(NOT block IN_LIST resolved_blocks)
                    message(
                        FATAL_ERROR
                        "SoC core profile '${name}' enables +${feature} but requires RTL block '${block}'"
                    )
                endif()
            endforeach()
        elseif(define IN_LIST defines)
            message(
                FATAL_ERROR
                "SoC core profile '${name}' defines '${define}' but the firmware feature '${feature}' is disabled"
            )
        endif()
    endforeach()
endfunction()

function(doom_cpu_add_core_profile name)
    cmake_parse_arguments(
        PARSE_ARGV 1
        CORE
        "RTL_ONLY"
        ""
        "EXTENSIONS;PARAMETERS;BLOCKS;CONFIG_ALIASES;MICROARCH"
    )
    if(CORE_UNPARSED_ARGUMENTS OR CORE_KEYWORDS_MISSING_VALUES)
        message(FATAL_ERROR "Invalid SoC core profile '${name}'")
    endif()
    _doom_cpu_check_name("core profile" "${name}")
    get_property(registered GLOBAL PROPERTY DOOM_CPU_CORE_EXTENSIONS)
    set(blocks "")
    set(defines "")
    set(toggles "")
    set(march rd32i)
    set(march_extensions "")
    list(REMOVE_DUPLICATES CORE_EXTENSIONS)
    foreach(extension IN LISTS CORE_EXTENSIONS)
        if(NOT extension IN_LIST registered)
            message(
                FATAL_ERROR
                "SoC core profile '${name}' selects unknown extension '${extension}'"
            )
        endif()
        set(key "DOOM_CPU_CORE_EXTENSION.${extension}")
        get_property(feature GLOBAL PROPERTY "${key}.MATTR")
        get_property(define GLOBAL PROPERTY "${key}.DEFINE")
        get_property(extension_blocks GLOBAL PROPERTY "${key}.BLOCKS")
        list(APPEND blocks ${extension_blocks})
        list(APPEND defines "${define}")
        list(APPEND toggles "+${feature}")
        # Clang spells the standard M extension as part of the base march.
        if(feature STREQUAL "m")
            set(march rd32im)
        else()
            string(APPEND march_extensions "+${feature}")
        endif()
    endforeach()
    list(APPEND blocks ${CORE_BLOCKS})
    list(REMOVE_DUPLICATES blocks)
    list(JOIN toggles "," mattr)
    _doom_cpu_check_core_features("${name}" "${mattr}" "${defines}" "${blocks}")

    set(core_blocks ${blocks} risc_doom_core)
    _doom_cpu_resolve_core_microarch("${name}" "${CORE_MICROARCH}" "${core_blocks}")
    get_property(knobs GLOBAL PROPERTY DOOM_CPU_CORE_MICROARCH)
    foreach(override IN LISTS CORE_PARAMETERS)
        string(REGEX REPLACE "=.*$" "" parameter_name "${override}")
        string(TOLOWER "${parameter_name}" knob)
        if(knob IN_LIST knobs)
            message(
                FATAL_ERROR
                "Core profile '${name}' must select '${parameter_name}' through MICROARCH"
            )
        endif()
    endforeach()
    list(APPEND defines ${microarch_defines})

    set(options "")
    if(defines)
        list(APPEND options DEFINES ${defines})
    endif()
    if(blocks)
        list(APPEND options DEPENDS ${blocks})
    endif()
    if(CORE_PARAMETERS)
        list(APPEND options PARAMETERS ${CORE_PARAMETERS})
    endif()
    foreach(config IN ITEMS "${name}" ${CORE_CONFIG_ALIASES})
        doom_cpu_add_design_config(DESIGN risc_doom_core NAME "${config}" ${options})
    endforeach()
    list(APPEND blocks risc_doom_core)
    set(key "DOOM_CPU_SOC_CORE.${name}")
    set_property(GLOBAL APPEND PROPERTY DOOM_CPU_SOC_CORES "${name}")
    set_property(GLOBAL PROPERTY "${key}.MARCH" "${march}${march_extensions}")
    set_property(GLOBAL PROPERTY "${key}.MATTR" "${mattr}")
    set_property(GLOBAL PROPERTY "${key}.EXTENSIONS" "${CORE_EXTENSIONS}")
    set_property(GLOBAL PROPERTY "${key}.RTL_ONLY" "${CORE_RTL_ONLY}")
    set_property(GLOBAL PROPERTY "${key}.BLOCKS" "${blocks}")
    set_property(GLOBAL PROPERTY "${key}.EXTRA_BLOCKS" "${CORE_BLOCKS}")
    set_property(GLOBAL PROPERTY "${key}.DEFINES" "${defines}")
    set_property(GLOBAL PROPERTY "${key}.PARAMETERS" "${CORE_PARAMETERS}")
    set_property(GLOBAL PROPERTY "${key}.MICROARCH" "${microarch_values}")
    set_property(GLOBAL PROPERTY "${key}.MICROARCH_DEFINES" "${microarch_defines}")
    set_property(GLOBAL PROPERTY "${key}.CONFIG_ALIASES" "${CORE_CONFIG_ALIASES}")
endfunction()

# Replace knob selections, rejecting a delta that sets one knob twice.
function(_doom_cpu_apply_microarch selections delta output)
    set(result "${selections}")
    set(changed "")
    foreach(setting IN LISTS delta)
        if(NOT setting MATCHES "^([a-z][a-z0-9_]*)=([^=]+)$")
            message(FATAL_ERROR "Expected a knob assignment in '${setting}'")
        endif()
        set(knob "${CMAKE_MATCH_1}")
        if(knob IN_LIST changed)
            message(FATAL_ERROR "Micro-architecture delta sets '${knob}' more than once")
        endif()
        list(APPEND changed "${knob}")
        list(FILTER result EXCLUDE REGEX "^${knob}=")
        list(APPEND result "${setting}")
    endforeach()
    set(${output} "${result}" PARENT_SCOPE)
endfunction()

# Register an RTL-only profile with BASE's ISA and a different micro-architecture.
function(doom_cpu_add_derived_core_profile name base)
    cmake_parse_arguments(PARSE_ARGV 2 DERIVED "" "" "MICROARCH")
    set(core "DOOM_CPU_SOC_CORE.${base}")
    get_property(selections GLOBAL PROPERTY "${core}.MICROARCH")
    if(NOT selections OR DERIVED_UNPARSED_ARGUMENTS OR NOT DERIVED_MICROARCH)
        message(
            FATAL_ERROR
            "Derived core profile '${name}' needs a registered BASE and a MICROARCH delta"
        )
    endif()
    _doom_cpu_apply_microarch("${selections}" "${DERIVED_MICROARCH}" selected)
    get_property(extensions GLOBAL PROPERTY "${core}.EXTENSIONS")
    get_property(parameters GLOBAL PROPERTY "${core}.PARAMETERS")
    get_property(blocks GLOBAL PROPERTY "${core}.EXTRA_BLOCKS")
    foreach(setting IN LISTS selected)
        string(REPLACE "=" ";" parts "${setting}")
        list(GET parts 0 knob)
        list(GET parts 1 value)
        get_property(required GLOBAL PROPERTY "DOOM_CPU_CORE_MICROARCH.${knob}.BLOCKS.${value}")
        list(APPEND blocks ${required})
    endforeach()
    list(REMOVE_DUPLICATES blocks)
    set(options RTL_ONLY MICROARCH ${selected})
    foreach(field IN ITEMS extensions blocks parameters)
        if(${field})
            string(TOUPPER "${field}" key)
            list(APPEND options "${key}" ${${field}})
        endif()
    endforeach()
    doom_cpu_add_core_profile("${name}" ${options})
endfunction()

# Derive BASE-<knob>-<value> for every value that BASE does not select, so each
# registered knob mode is regressed with every other knob at BASE's setting.
function(doom_cpu_add_core_ablations base)
    get_property(selections GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${base}.MICROARCH")
    if(NOT selections)
        message(FATAL_ERROR "Core ablations need a registered base profile, not '${base}'")
    endif()
    get_property(knobs GLOBAL PROPERTY DOOM_CPU_CORE_MICROARCH)
    foreach(knob IN LISTS knobs)
        get_property(values GLOBAL PROPERTY "DOOM_CPU_CORE_MICROARCH.${knob}.VALUES")
        string(REPLACE "_" "-" knob_label "${knob}")
        foreach(value IN LISTS values)
            if(NOT "${knob}=${value}" IN_LIST selections)
                doom_cpu_add_derived_core_profile(
                    "${base}-${knob_label}-${value}"
                    "${base}"
                    MICROARCH "${knob}=${value}"
                )
            endif()
        endforeach()
    endforeach()
endfunction()

# Every distinct RTL configuration among the registered core profiles, in
# registration order. Profiles with identical defines, parameters and blocks
# share one regression run.
function(doom_cpu_core_regression_profiles output)
    get_property(cores GLOBAL PROPERTY DOOM_CPU_SOC_CORES)
    set(seen "")
    set(distinct "")
    foreach(core IN LISTS cores)
        set(signature "")
        foreach(field IN ITEMS DEFINES PARAMETERS BLOCKS)
            get_property(values GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${core}.${field}")
            list(SORT values)
            list(JOIN values "," values)
            string(APPEND signature "${field}:${values}|")
        endforeach()
        string(SHA1 signature "${signature}")
        if(NOT signature IN_LIST seen)
            list(APPEND seen "${signature}")
            list(APPEND distinct "${core}")
        endif()
    endforeach()
    set(${output} "${distinct}" PARENT_SCOPE)
endfunction()
