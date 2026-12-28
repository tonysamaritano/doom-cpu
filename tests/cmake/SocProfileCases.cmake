# CTest's PASS_REGULAR_EXPRESSION ignores the exit code. Require both
# a failing configuration and the diagnostic for the rejected declaration.
set(soc_profile_script "${CMAKE_CURRENT_LIST_DIR}/SocProfiles.cmake")
if(CMAKE_SCRIPT_MODE_FILE)
    cmake_minimum_required(VERSION 3.28)
    execute_process(
        COMMAND "${CMAKE_COMMAND}" ${CASE_ARGS} -P "${soc_profile_script}"
        RESULT_VARIABLE status
        ERROR_VARIABLE error
    )
    # CMake wraps diagnostics to fit the terminal width.
    string(REGEX REPLACE "[ \t\r\n]+" " " reason "${error}")
    string(FIND "${reason}" "${EXPECTED}" match)
    if(NOT status MATCHES "^[1-9][0-9]*$" OR match EQUAL -1 OR NOT EXPECTED)
        message(FATAL_ERROR "Expected rejection '${EXPECTED}', got status ${status}: ${error}")
    endif()
    return()
endif()

function(add_soc_profile_rejection name diagnostic)
    add_test(
        NAME soc.profiles.reject.${name}
        COMMAND
            "${CMAKE_COMMAND}" "-DCASE_ARGS=${ARGN}" "-DEXPECTED=${diagnostic}" -P
            "${CMAKE_CURRENT_FUNCTION_LIST_FILE}"
    )
endfunction()

set(soc_profile_cases
    "UNSUPPORTED_RTL_INSTANCE|Unsupported RTL instance 'uart1'"
    "WRONG_RTL_BLOCK|RTL instance 'uart0' belongs to block 'uart'"
    "UNKNOWN_INSTANCE_PARAMETER|Unknown SoC top parameter 'UART0_TEST_UNKNOWN_PARAMETER'"
    "UNKNOWN_CORE_PARAMETER|Unknown SoC top parameter 'CORE_TEST_UNKNOWN_PARAMETER'"
    "UNKNOWN_EXTENSION|selects unknown extension 'missing'"
    "UNKNOWN_MICROARCH|unknown microarchitecture knob 'missing'"
    "ILLEGAL_MICROARCH_VALUE|illegal microarchitecture value 'fetch=midway'"
    "MISSING_MICROARCH_BLOCK|requires RTL block 'instruction_cache'"
    "SERIAL_FETCH_SKID|requires 'fetch=pipelined'"
    "UNSATISFIED_MICROARCH_REQUIRES|requires 'fetch=serial'"
    "DUPLICATE_MICROARCH_SELECTION|microarchitecture knob 'fetch' more than once"
    "MICROARCH_PARAMETER_OVERRIDE|must select 'DATA_OUTSTANDING' through MICROARCH"
    "MISSING_ENABLE|SoC top must expose ENABLE_UART1"
    "OVERLAP|Overlapping MMIO windows in 'overlap'"
    "MISSING_DATA_REGION|Data region must be a selected memory"
    "WRITABLE_ROM|ROM cannot hold writable data or the stack"
    "DUPLICATE_RTL_INSTANCE|Multiple windows select RTL instance 'uart0'"
)
foreach(entry IN LISTS soc_profile_cases)
    string(REPLACE "|" ";" entry "${entry}")
    list(GET entry 0 check)
    list(GET entry 1 diagnostic)
    string(TOLOWER "${check}" name)
    string(REPLACE "_" "-" name "${name}")
    add_soc_profile_rejection("${name}" "${diagnostic}" -DCHECK_${check}=ON)
endforeach()

block()
    get_property(extensions GLOBAL PROPERTY DOOM_CPU_CORE_EXTENSIONS)
    foreach(extension IN LISTS extensions)
        set(key "DOOM_CPU_CORE_EXTENSION.${extension}")
        get_property(feature GLOBAL PROPERTY "${key}.MATTR")
        get_property(define GLOBAL PROPERTY "${key}.DEFINE")
        get_property(blocks GLOBAL PROPERTY "${key}.BLOCKS")
        list(GET blocks 0 block)
        set(compiler "enables +${feature} but requires RTL define '${define}'")
        set(rtl "defines '${define}' but the firmware feature '${feature}' is disabled")
        set(sources "enables +${feature} but requires RTL block '${block}'")
        foreach(mismatch IN ITEMS compiler rtl sources)
            add_soc_profile_rejection(
                "${extension}-${mismatch}"
                "SoC core profile 'bad_core' ${${mismatch}}"
                -DCHECK_FEATURE=${extension}
                -DCHECK_FEATURE_MISMATCH=${mismatch}
            )
        endforeach()
    endforeach()
endblock()

add_test(
    NAME soc.profiles.dummy-extension
    COMMAND "${CMAKE_COMMAND}" -DCHECK_DUMMY_EXTENSION=ON -P "${soc_profile_script}"
)
