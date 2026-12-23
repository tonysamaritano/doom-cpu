# Each rejected declaration must fail configuration with its own diagnostic.
set(soc_profile_script "${CMAKE_CURRENT_LIST_DIR}/SocProfiles.cmake")
set(soc_profile_cases
    "UNSUPPORTED_RTL_INSTANCE|Unsupported RTL instance 'uart1'"
    "WRONG_RTL_BLOCK|RTL instance 'uart0' belongs to block 'uart'"
    "UNKNOWN_INSTANCE_PARAMETER|Unknown SoC top parameter 'UART0_TEST_UNKNOWN_PARAMETER'"
    "UNKNOWN_CORE_PARAMETER|Unknown SoC top parameter 'CORE_TEST_UNKNOWN_PARAMETER'"
    "UNKNOWN_EXTENSION|selects unknown extension 'missing'"
    "UNKNOWN_MICROARCH|unknown[ \r\n]+microarchitecture[ \r\n]+knob[ \r\n]+'missing'"
    "ILLEGAL_MICROARCH_VALUE|illegal[ \r\n]+microarchitecture[ \r\n]+value[ \r\n]+'fetch=midway'"
    "MISSING_MICROARCH_BLOCK|requires[ \r\n]+RTL[ \r\n]+block[ \r\n]+'instruction_cache'"
    "UNSATISFIED_MICROARCH_REQUIRES|requires[ \r\n]+'fetch=serial'"
    "DUPLICATE_MICROARCH_SELECTION|microarchitecture[ \r\n]+knob[ \r\n]+'fetch'[ \r\n]+more[ \r\n]+than[ \r\n]+once"
    "MICROARCH_PARAMETER_OVERRIDE|must[ \r\n]+select[ \r\n]+'DATA_OUTSTANDING'[ \r\n]+through[ \r\n]+MICROARCH"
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
    add_test(
        NAME soc.profiles.reject.${name}
        COMMAND "${CMAKE_COMMAND}" -DCHECK_${check}=ON -P "${soc_profile_script}"
    )
    set_tests_properties(
        soc.profiles.reject.${name}
        PROPERTIES PASS_REGULAR_EXPRESSION "${diagnostic}"
    )
endforeach()

foreach(feature IN ITEMS m dfix dspot dlbux)
    foreach(mismatch IN ITEMS compiler rtl sources)
        add_test(
            NAME soc.profiles.reject.${feature}-${mismatch}
            COMMAND
                "${CMAKE_COMMAND}" -DCHECK_FEATURE=${feature} -DCHECK_FEATURE_MISMATCH=${mismatch}
                -P "${soc_profile_script}"
        )
        set_tests_properties(
            soc.profiles.reject.${feature}-${mismatch}
            PROPERTIES PASS_REGULAR_EXPRESSION "SoC core profile 'bad_core' (enables|defines)"
        )
    endforeach()
endforeach()

add_test(
    NAME soc.profiles.dummy-extension
    COMMAND "${CMAKE_COMMAND}" -DCHECK_DUMMY_EXTENSION=ON -P "${soc_profile_script}"
)
