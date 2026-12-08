function(doom_cpu_add_microarch_sweep ladder image benchmark)
    set(target "sweep-microarch-${ladder}")
    if(NOT TARGET doomgeneric_index_reference)
        # The normal image target reports a missing DoomGeneric submodule.
        add_custom_target("${target}" DEPENDS "${image}")
        if(BUILD_TESTING)
            add_dependencies(doom-test-inputs "${image}")
        endif()
        return()
    endif()

    set(directory "${PROJECT_BINARY_DIR}/targets/${target}")
    set(prefix "DOOM_CPU_CORE_LADDERS.${ladder}")
    get_property(rungs GLOBAL PROPERTY "${prefix}.RUNGS")
    get_property(final GLOBAL PROPERTY "${prefix}.FINAL")
    list(GET rungs 0 start)
    set(manifest "rung\tindex\tlabel\tkind\tcommit\tdelta\tprofile\tflags\tsim\tmarch\tmattr\tstats\ttop\txc7_stats\txc7_memories\txc7_macros\n")
    set(sweep_inputs "")
    foreach(rung IN LISTS rungs)
        foreach(field IN ITEMS INDEX LABEL KIND COMMIT DELTA)
            get_property(${field} GLOBAL PROPERTY "${prefix}.${rung}.${field}")
        endforeach()
        list(JOIN DELTA ", " DELTA)
        set(profile "${rung}-index-bench")
        doom_cpu_index_benchmark_flags("${profile}" flags)
        list(JOIN flags " " flags)
        set(runner "${profile}-sim")
        set(synthesis "risc-doom-core-${rung}-nangate45-synth")
        set(estimate "risc-doom-core-${rung}-xc7-estimate-synth")
        get_target_property(sim "${runner}" DOOM_CPU_RUNNER_EXECUTABLE)
        get_target_property(stats "${synthesis}" DOOM_CPU_SYNTHESIS_STATS)
        get_target_property(top "${synthesis}" DOOM_CPU_TOP)
        get_target_property(xc7_stats "${estimate}" DOOM_CPU_ESTIMATE_STATS)
        get_target_property(xc7_memories "${estimate}" DOOM_CPU_ESTIMATE_MEMORIES)
        get_target_property(xc7_macros "${estimate}" DOOM_CPU_ESTIMATE_MACROS)
        list(JOIN xc7_macros "," xc7_macros)
        get_property(march GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${rung}.MARCH")
        get_property(mattr GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${rung}.MATTR")
        string(APPEND manifest
            "${rung}\t${INDEX}\t${LABEL}\t${KIND}\t${COMMIT}\t${DELTA}\t${profile}\t${flags}\t${sim}\t${march}\t${mattr}\t${stats}\t${top}\t${xc7_stats}\t${xc7_memories}\t${xc7_macros}\n")
        list(APPEND sweep_inputs "${runner}" "${synthesis}" "${estimate}")
    endforeach()
    file(CONFIGURE OUTPUT "${directory}/rungs.tsv" CONTENT "@manifest@" @ONLY)

    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    foreach(field IN ITEMS ROM ELF MARCH MATTR)
        get_target_property(image_${field} "${image}" "DOOM_CPU_FIRMWARE_${field}")
    endforeach()
    foreach(field IN ITEMS RECEIPT SIMULATOR PROFILE FRAMES WATCHDOG)
        get_target_property(base_${field} "${benchmark}" "DOOM_CPU_BENCHMARK_${field}")
    endforeach()
    set(checker "${CMAKE_CURRENT_FUNCTION_LIST_DIR}/microarch_sweep.py")
    set(common_command "${Python3_EXECUTABLE}" -B "${checker}"
        --manifest "${directory}/rungs.tsv" --final "${final}"
        --rom "${image_ROM}" --elf "${image_ELF}" --march "${image_MARCH}" "--mattr=${image_MATTR}"
        --objdump "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
        --reference "$<TARGET_FILE:doomgeneric_index_reference>" --wad "${doomgeneric_wad}")
    doom_cpu_index_benchmark_flags("${base_PROFILE}" base_flags)
    list(JOIN base_flags " " base_flags)
    set(firmware_inputs ${image} doomgeneric_index_reference doomgeneric-wad llvm-objdump)
    add_custom_target("${target}"
        COMMAND ${common_command} --output "${directory}"
            --base-receipt "${base_RECEIPT}" --base-sim "${base_SIMULATOR}"
            "--base-flags=${base_flags}" --base-profile "${base_PROFILE}" --base-frames "${base_FRAMES}" --base-watchdog "${base_WATCHDOG}"
        DEPENDS ${sweep_inputs} ${firmware_inputs} "${benchmark}"
        USES_TERMINAL VERBATIM)

    if(BUILD_TESTING)
        add_dependencies(doom-test-inputs ${firmware_inputs} "${start}-index-bench-sim" "${final}-index-bench-sim")
        add_test(NAME "doom.ladder.${ladder}.smoke"
            COMMAND ${common_command} --output "${directory}/smoke" --smoke)
        set_tests_properties("doom.ladder.${ladder}.smoke" PROPERTIES LABELS doom TIMEOUT 600)
    endif()
endfunction()
