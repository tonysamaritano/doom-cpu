# CTest discovers nested Verilator suites only after their builds are configured.
# Gather the test providers from their manifests, including new design variants.
include("${CMAKE_CURRENT_LIST_DIR}/rtl/sram_arbiter/Proof.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/rtl/soc/Proof.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/rtl/texel_colormap_cache/Proof.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/rtl/texel_pipeline/Proof.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/rtl/texel_pipeline_v1/Proof.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/rtl/sram_bank/Checks.cmake")
get_property(simulations GLOBAL PROPERTY DOOM_CPU_TEST_SIMULATIONS)
add_test(
    NAME arty_a7.rom
    COMMAND
        "${CMAKE_COMMAND}" "-DWORK=${PROJECT_BINARY_DIR}/targets/test-fpga-rom" -P
        "${CMAKE_CURRENT_LIST_DIR}/cmake/FpgaRom.cmake"
)
add_custom_target(
    check-arty-a7-lights
    COMMAND
        "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
        --no-tests=error -R "^arty_a7[.](lights|packaging)$"
    DEPENDS arty-a7-lights-sim arty-a7-lights-synth
    USES_TERMINAL
    VERBATIM
)
add_custom_target(
    check-arty-a7
    COMMAND
        "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
        --no-tests=error -R
        "^(arty_a7[.](boot|lights|rom|packaging)|(rtl[.])?firmware[.]uart-echo)$"
    DEPENDS
        arty-a7-lights-sim
        arty-a7-lights-synth
        arty-a7-sim
        arty-a7-synth
        rd32-interpreter
        rd32i-sim
    USES_TERMINAL
    VERBATIM
)

get_property(arty_core GLOBAL PROPERTY DOOM_CPU_SOC.rd32imd-arty.CORE)
add_custom_target(
    check-arty-a7-rd32imd
    COMMAND
        "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
        --no-tests=error -R
        "^(arty_a7[.](rd32imd-arty[.]boot|rom|packaging)$|risc_doom[.]core[.]${arty_core}[.])"
    DEPENDS
        arty-a7-rd32imd-sim
        arty-a7-rd32imd-synth
        risc-doom-core-${arty_core}-sim
        risc-doom-core-${arty_core}-proof
    USES_TERMINAL
    VERBATIM
)

# Both 65 MHz applications use the same board model. The working directory
# selects the ROM loaded by $readmemh at startup.
block()
    ExternalProject_Get_Property(arty-a7-rd32imd-sim BINARY_DIR)
    get_target_property(mem arty-a7-pixels-rom DOOM_CPU_MEM)
    cmake_path(GET mem PARENT_PATH rom_dir)
    add_test(
        NAME arty_a7.pixels
        COMMAND "${BINARY_DIR}/tests/arty_a7_test" pixels
        WORKING_DIRECTORY "${rom_dir}"
    )
    set_tests_properties(arty_a7.pixels PROPERTIES LABELS rtl-firmware)
    add_dependencies(rtl-firmware-test-inputs arty-a7-pixels-rom arty-a7-rd32imd-sim)
endblock()
add_custom_target(
    check-arty-a7-pixels
    COMMAND
        "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
        --no-tests=error -R
        "^(arty_a7[.](pixels|pixels_host|rom|packaging)$|risc_doom[.]core[.]${arty_core}[.])"
    DEPENDS
        arty-a7-rd32imd-sim
        arty-a7-pixels-rom
        arty-a7-pixels-synth
        risc-doom-core-${arty_core}-sim
        risc-doom-core-${arty_core}-proof
    USES_TERMINAL
    VERBATIM
)

add_custom_target(
    check-arty-a7-tp1
    COMMAND
        "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
        --no-tests=error -R
        "^(arty_a7[.](rd32imd-arty-tp1[.]boot|pixels_host|rom|packaging)$|risc_doom[.]core[.]${arty_core}[.]|texel_pipeline_v1[.]|soc[.]profiles([.]|$))"
    DEPENDS
        arty-a7-tp1-sim
        arty-a7-tp1-synth
        risc-doom-core-${arty_core}-sim
        risc-doom-core-${arty_core}-proof
        texel-pipeline-v1-sim
        texel-pipeline-v1-proof
    USES_TERMINAL
    VERBATIM
)

include("${CMAKE_CURRENT_LIST_DIR}/rtl/ArtyGameTests.cmake")
include("${CMAKE_CURRENT_LIST_DIR}/rtl/Ddr3Tests.cmake")
add_custom_target(
    check-arty-a7-ddr3
    COMMAND
        "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
        --no-tests=error -R "^(ddr3_|arty_a7[.]packaging)"
    DEPENDS ddr3-bench-sim ddr3-console-sim ddr3-controller-test-inputs
    USES_TERMINAL
    VERBATIM
)
add_executable(spi-lcd-test EXCLUDE_FROM_ALL "${CMAKE_CURRENT_LIST_DIR}/software/spi_lcd.cpp")
target_link_libraries(spi-lcd-test PRIVATE rd32-sim-io)
set_target_properties(
    spi-lcd-test
    PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${PROJECT_BINARY_DIR}/targets/spi-lcd-test"
)
add_test(NAME display.spi-lcd COMMAND spi-lcd-test)

add_executable(pin-script-test EXCLUDE_FROM_ALL "${CMAKE_CURRENT_LIST_DIR}/software/pin_script.cpp")
target_link_libraries(pin-script-test PRIVATE rd32-sim-io)
set_target_properties(
    pin-script-test
    PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${PROJECT_BINARY_DIR}/targets/pin-script-test"
)
add_test(NAME input_levels.script COMMAND pin-script-test)

add_executable(
    arty-clock-test
    EXCLUDE_FROM_ALL
    "${CMAKE_CURRENT_LIST_DIR}/software/clock_schedule.cpp"
)
target_compile_features(arty-clock-test PRIVATE cxx_std_17)
set_target_properties(
    arty-clock-test
    PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${PROJECT_BINARY_DIR}/targets/arty-clock-test"
)
add_test(NAME arty.clock-schedule COMMAND arty-clock-test)

add_executable(
    button-stream-test
    EXCLUDE_FROM_ALL
    "${CMAKE_CURRENT_LIST_DIR}/software/button_stream.c"
)
target_link_libraries(button-stream-test PRIVATE button-stream-native)
set_target_properties(
    button-stream-test
    PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${PROJECT_BINARY_DIR}/targets/button-stream-test"
)
add_test(NAME input_levels.stream COMMAND button-stream-test)

add_executable(
    console-drain-test
    EXCLUDE_FROM_ALL
    "${CMAKE_CURRENT_LIST_DIR}/software/console_drain.c"
)
target_include_directories(
    console-drain-test
    PRIVATE
        "${PROJECT_SOURCE_DIR}/firmware/examples/doomgeneric"
        "${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}"
)
set_target_properties(
    console-drain-test
    PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${PROJECT_BINARY_DIR}/targets/console-drain-test"
)
add_test(NAME display.tp1-drain COMMAND console-drain-test)

add_executable(
    heretic-span-test
    EXCLUDE_FROM_ALL
    "${CMAKE_CURRENT_LIST_DIR}/software/heretic_span.c"
)
target_include_directories(
    heretic-span-test
    PRIVATE "${PROJECT_SOURCE_DIR}/firmware/examples/heretic"
)
set_target_properties(
    heretic-span-test
    PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${PROJECT_BINARY_DIR}/targets/heretic-span-test"
)
add_test(NAME heretic.span COMMAND heretic-span-test)

foreach(test IN ITEMS samples edges memory fuzz)
    add_executable(
        arty-${test}-test
        EXCLUDE_FROM_ALL
        "${CMAKE_CURRENT_LIST_DIR}/software/arty_${test}.c"
    )
    target_include_directories(
        arty-${test}-test
        PRIVATE
            "${PROJECT_SOURCE_DIR}/firmware/examples/doomgeneric"
            "${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}"
    )
    set_target_properties(
        arty-${test}-test
        PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${PROJECT_BINARY_DIR}/targets/arty-${test}-test"
    )
    add_test(NAME arty_demo1.${test} COMMAND arty-${test}-test)
endforeach()

# Exercise the guest's copies without interposing on the host C library.
foreach(test IN ITEMS samples memory)
    target_sources(
        arty-${test}-test
        PRIVATE "${PROJECT_SOURCE_DIR}/firmware/examples/doomgeneric/arty_memory.c"
    )
    target_compile_definitions(
        arty-${test}-test
        PRIVATE ARTY_DEMO1=1 memcpy=arty_memcpy memset=arty_memset _FORTIFY_SOURCE=0
    )
    target_compile_options(arty-${test}-test PRIVATE -fno-builtin)
endforeach()

add_executable(
    rd32-interpreter-test
    EXCLUDE_FROM_ALL
    "${CMAKE_CURRENT_LIST_DIR}/software/rd32_interpreter.cpp"
)
target_link_libraries(rd32-interpreter-test PRIVATE rd32-machine)
add_test(
    NAME interpreter.runner-errors
    COMMAND
        "${CMAKE_COMMAND}" "-DSIM=$<TARGET_FILE:rd32-interpreter>"
        "-DWORK=${PROJECT_BINARY_DIR}/targets/rd32-interpreter/tests/runner-errors" -P
        "${CMAKE_CURRENT_LIST_DIR}/software/interpreter_errors.cmake"
)
set_tests_properties(interpreter.runner-errors PROPERTIES LABELS "host;interpreter")
set_target_properties(
    rd32-interpreter-test
    PROPERTIES RUNTIME_OUTPUT_DIRECTORY "${PROJECT_BINARY_DIR}/targets/rd32-interpreter"
)
get_target_property(interpreter_profiles rd32-interpreter DOOM_CPU_PROFILES)
foreach(profile IN LISTS interpreter_profiles)
    get_property(core GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.CORE")
    get_property(enabled GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${core}.EXTENSIONS")
    set(expected_m off)
    if("m" IN_LIST enabled)
        set(expected_m on)
    endif()
    add_test(NAME interpreter.isa.${profile} COMMAND rd32-interpreter-test ${profile} ${expected_m})
    set_tests_properties(interpreter.isa.${profile} PROPERTIES LABELS "host;interpreter")
endforeach()
add_test(
    NAME interpreter.profile-configuration
    COMMAND
        "${CMAKE_COMMAND}" "-DREPO=${PROJECT_SOURCE_DIR}" "-DCXX=${CMAKE_CXX_COMPILER}"
        "-DWORK=${PROJECT_BINARY_DIR}/targets/rd32-interpreter/tests/profiles" -P
        "${CMAKE_CURRENT_LIST_DIR}/cmake/InterpreterProfiles.cmake"
)
set_tests_properties(interpreter.profile-configuration PROPERTIES LABELS "host;interpreter")
add_dependencies(interpreter-test-inputs rd32-interpreter-test)
add_custom_target(
    check-rd32-interpreter
    COMMAND
        "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" -L "^interpreter$"
        --no-tests=error --output-on-failure
    DEPENDS interpreter-test-inputs
    USES_TERMINAL
    VERBATIM
)

add_custom_target(
    check-project
    COMMAND
        "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
        --no-tests=error
    USES_TERMINAL
    VERBATIM
)
if(TARGET nuttx-test-inputs)
    add_dependencies(check-project nuttx-test-inputs)
endif()
get_property(rtl_proofs GLOBAL PROPERTY DOOM_CPU_RTL_PROOFS)
get_property(proof_logs GLOBAL PROPERTY DOOM_CPU_RTL_PROOF_LOGS)
add_dependencies(
    check-project
    interpreter-test-inputs
    ddr3-controller-test-inputs
    ${simulations}
    rtl-firmware-test-inputs
    doom-test-inputs
    doom-poc-test
    doom-stream-test
    spi-lcd-test
    pin-script-test
    arty-clock-test
    button-stream-test
    heretic-span-test
    arty-samples-test
    arty-edges-test
    arty-memory-test
    arty-fuzz-test
    check-rd32i-mc
    check-rd32i-link
    check-rd32i-codegen
    check-rd32i-clang
    ${rtl_proofs}
    verilator
)

add_test(
    NAME texel_pipeline.register_map
    COMMAND
        "${CMAKE_COMMAND}" "-DREGISTERS=${DOOM_CPU_TEXEL_PIPELINE_REG_DIR}"
        "-DTP1=${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}" -P
        "${CMAKE_CURRENT_LIST_DIR}/cmake/TexelPipelineRegisters.cmake"
)
add_test(
    NAME soc.firmware_map
    COMMAND
        "${CMAKE_COMMAND}" "-DTARGETS=${PROJECT_BINARY_DIR}/targets" -P
        "${CMAKE_CURRENT_LIST_DIR}/cmake/FirmwareSocMap.cmake"
)

foreach(case IN ITEMS unbound unbound-second)
    add_test(
        NAME synthesis.memory_macro.reject.${case}
        COMMAND
            "${CMAKE_COMMAND}" -S "${CMAKE_CURRENT_LIST_DIR}/cmake/memory-macro" -B
            "${PROJECT_BINARY_DIR}/targets/test-memory-macro-${case}" "-DCASE=${case}"
    )
endforeach()
set_tests_properties(
    synthesis.memory_macro.reject.unbound
    synthesis.memory_macro.reject.unbound-second
    PROPERTIES
        PASS_REGULAR_EXPRESSION "has no binding for memory macro[ \r\n]+'texel_colormap_bank'"
)

include("${CMAKE_CURRENT_LIST_DIR}/cmake/SocLint.cmake")
add_test(
    NAME arty.storage-clock
    COMMAND
        "${Python3_EXECUTABLE}" -I -B "${CMAKE_CURRENT_LIST_DIR}/cmake/check_storage_clock.py"
        "${PROJECT_BINARY_DIR}/targets/storage-clock-test" "${CMAKE_COMMAND}" "${CMAKE_C_COMPILER}"
        "${CMAKE_CXX_COMPILER}"
)
set_tests_properties(arty.storage-clock PROPERTIES LABELS host TIMEOUT 240)

# The timer tests also verilate two cores. Configure with their current
# options before Ninja can regenerate either model using the old defines.
include("${CMAKE_CURRENT_LIST_DIR}/rtl/irq_timer/Profiles.cmake")
foreach(profile IN LISTS IRQ_BOUNDARY_PROFILES)
    get_target_property(inputs risc-doom-core-${profile}-sim DOOM_CPU_MODEL_INPUTS)
    ExternalProject_Add_StepDependencies(irq-timer-sim configure "${inputs}")
endforeach()

find_package(Python3 REQUIRED COMPONENTS Interpreter)
add_test(
    NAME build.proof-times
    COMMAND "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/rtl/check_proof_times.py"
)
set_property(TEST build.proof-times PROPERTY LABELS "host;rtl-ci")
block()
    ExternalProject_Get_Property(verilator INSTALL_DIR)
    add_test(
        NAME build.verilator-sources
        COMMAND
            "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/cmake/verilator-model/check.py"
            "${CMAKE_COMMAND}" "${PROJECT_BINARY_DIR}/targets/verilator-model-test"
            "-DCMAKE_BUILD_TYPE:STRING=Release" "-Dverilator_DIR:PATH=${INSTALL_DIR}"
            "-DCMAKE_CXX_COMPILER:FILEPATH=${CMAKE_CXX_COMPILER}"
            "-DCMAKE_OSX_SYSROOT:STRING=${CMAKE_OSX_SYSROOT}"
    )
    set_property(TEST build.verilator-sources PROPERTY LABELS rtl-ci)
endblock()

# The RTL job has no submodules, guest tools or physical platform. Build
# every eligible provider before asking CTest which tests it registered.
get_property(rtl_simulations GLOBAL PROPERTY DOOM_CPU_RTL_CI_SIMULATIONS)
# Use the same labels for discovery and the audit. Only registered providers
# may contribute nested RTL suites, even in an incremental build.
list(TRANSFORM rtl_simulations PREPEND "rtl-provider-" OUTPUT_VARIABLE providers)
set(host_labels host)
set(rtl_labels rtl-ci soc-lint ${providers})
set(guest_labels
    guest-ci
    firmware
    firmware-link
    rtl-firmware
    arty-ci
    cached-ci
    arty-demo1
)
foreach(lane IN ITEMS host rtl guest)
    list(JOIN ${lane}_labels "|" selection)
    set(${lane}_selection "^(${selection})$")
endforeach()
add_custom_target(
    check-rtl-ci
    COMMAND
        "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/rtl/check_ci.py"
        "${CMAKE_CTEST_COMMAND}" "${rtl_selection}" ${providers} --proof-logs ${proof_logs}
    DEPENDS verilator ${rtl_simulations} ${rtl_proofs}
    USES_TERMINAL
    VERBATIM
)

block()
    find_package(Python3 REQUIRED COMPONENTS Interpreter)
    get_property(btb GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${ARTY_GAME_CPU}.MICROARCH")
    list(FILTER btb INCLUDE REGEX "^branch_target_buffer=")
    if(NOT btb MATCHES "^branch_target_buffer=([0-9]+)$")
        message(FATAL_ERROR "Missing or invalid branch_target_buffer for ${ARTY_GAME_CPU}")
    endif()
    set(btb_entries "${CMAKE_MATCH_1}")
    get_property(configs GLOBAL PROPERTY DOOM_CPU_CACHED_ESTIMATES)
    set(sources "")
    foreach(config IN LISTS configs)
        doom_cpu_resolve_design(cached_soc ${config} portable)
        list(APPEND sources ${portable_SOURCES})
        set(target "arty-${config}-logic-estimate")
        add_test(
            NAME synthesis.cached.${config}
            COMMAND
                "${Python3_EXECUTABLE}" -B
                "${CMAKE_CURRENT_LIST_DIR}/cmake/check_cached_estimate.py" "${config}"
                "$<TARGET_PROPERTY:${target},DOOM_CPU_ESTIMATE_HIERARCHY>"
                "$<TARGET_PROPERTY:${target},DOOM_CPU_ESTIMATE_STATS>" "${btb_entries}"
        )
        set_property(TEST synthesis.cached.${config} PROPERTY LABELS arty-ci)
        set(mapping "arty-${config}-ecp5-map")
        add_test(
            NAME synthesis.cached.${config}.ecp5
            COMMAND
                "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/cmake/check_ecp5.py"
                "$<TARGET_PROPERTY:${mapping},DOOM_CPU_TOP>"
            WORKING_DIRECTORY "${PROJECT_BINARY_DIR}/targets/${mapping}"
        )
        set_property(TEST synthesis.cached.${config}.ecp5 PROPERTY LABELS arty-ci)
        add_dependencies(check-project "${target}" "${mapping}")
        add_dependencies(arty-ci-inputs "${target}" "${mapping}")
    endforeach()
    list(REMOVE_DUPLICATES sources)
    add_test(
        NAME synthesis.cached.boundary
        COMMAND
            "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/cmake/check_cached_sources.py"
            ${sources}
    )
    set_property(TEST synthesis.cached.boundary PROPERTY LABELS "host;arty-ci")
    add_test(
        NAME synthesis.cached.reject
        COMMAND
            "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/cmake/check_cached_mutations.py"
            "$<TARGET_PROPERTY:arty-lcd-boot-logic-estimate,DOOM_CPU_ESTIMATE_HIERARCHY>"
            "$<TARGET_PROPERTY:arty-lcd-boot-logic-estimate,DOOM_CPU_ESTIMATE_STATS>"
            "${btb_entries}"
            "$<TARGET_PROPERTY:arty-console-flash-stream-logic-estimate,DOOM_CPU_ESTIMATE_HIERARCHY>"
            "$<TARGET_PROPERTY:arty-console-flash-stream-logic-estimate,DOOM_CPU_ESTIMATE_STATS>"
    )
    set_property(TEST synthesis.cached.reject PROPERTY LABELS arty-ci)
    get_property(base GLOBAL PROPERTY DOOM_CPU_CORE_LADDERS.history.BASE)
    get_property(final GLOBAL PROPERTY DOOM_CPU_CORE_LADDERS.history.FINAL)
    set(reference "risc-doom-core-${base}-xc7-estimate-synth")
    set(final_rung "risc-doom-core-${final}-xc7-estimate-synth")
    add_test(
        NAME synthesis.xc7-history-parity
        COMMAND
            "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/firmware/check_xc7_estimates.py"
            "$<TARGET_PROPERTY:${reference},DOOM_CPU_TOP>"
            "$<TARGET_PROPERTY:${reference},DOOM_CPU_ESTIMATE_STATS>"
            "$<TARGET_PROPERTY:${final_rung},DOOM_CPU_ESTIMATE_STATS>"
    )
    set_property(TEST synthesis.xc7-history-parity PROPERTY LABELS "synthesis;guest-ci")
    add_dependencies(arty-ci-inputs "${reference}" "${final_rung}")
    add_dependencies(check-project "${reference}" "${final_rung}")
endblock()

include("${CMAKE_CURRENT_LIST_DIR}/physical/Tests.cmake")
if(DOOM_CPU_MEDIA)
    add_test(
        NAME viewer.def-lef
        COMMAND
            node "${CMAKE_CURRENT_LIST_DIR}/viewer/layout.cjs"
            "${PROJECT_SOURCE_DIR}/tools/viewer/layout.js"
    )
    add_test(
        NAME viewer.signal-modes
        COMMAND node "${CMAKE_CURRENT_LIST_DIR}/viewer/signal-modes.cjs"
    )
    add_test(
        NAME viewer.model
        COMMAND node "${CMAKE_CURRENT_LIST_DIR}/viewer/model.cjs" "${CMAKE_COMMAND}"
    )
    add_test(NAME viewer.director COMMAND node "${CMAKE_CURRENT_LIST_DIR}/viewer/director.mjs")
    add_test(NAME viewer.shot-keys COMMAND node "${CMAKE_CURRENT_LIST_DIR}/viewer/shot-keys.mjs")
    add_test(
        NAME viewer.circuit-activity
        COMMAND node "${CMAKE_CURRENT_LIST_DIR}/viewer/activity.mjs" "${CMAKE_COMMAND}"
    )
endif()
add_test(
    NAME toolchain.configure-recovery
    COMMAND
        "${CMAKE_COMMAND}" "-DMODULE=${PROJECT_SOURCE_DIR}/cmake/LLVM.cmake"
        "-DWORK=${PROJECT_BINARY_DIR}/tests/llvm-recovery" -P
        "${CMAKE_CURRENT_LIST_DIR}/cmake/LlvmBuildRecovery.cmake"
)

add_test(
    NAME build.patch-context
    COMMAND "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/cmake/check_renderer_patches.py"
)
add_test(
    NAME build.test-suites
    COMMAND
        "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/cmake/check_suites.py"
        "${CMAKE_CTEST_COMMAND}" ${host_labels} ${rtl_labels} ${guest_labels} ${nuttx_labels}
)
set(timed_labels ${guest_labels} ${nuttx_labels} nuttx-rtl nuttx-long)
list(JOIN timed_labels "," timed_suites)
set_tests_properties(
    build.test-suites
    PROPERTIES LABELS "host;rtl-ci;guest-ci" ENVIRONMENT "DOOM_CPU_TIMED_LABELS=${timed_suites}"
)

add_custom_target(
    check-guest-ci
    COMMAND
        "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
        --no-tests=error -L "${guest_selection}"
    DEPENDS
        firmware-test-inputs
        rtl-firmware-test-inputs
        doom-test-inputs
        arty-ci-inputs
        arty-a7-sim
        arty-a7-rd32imd-sim
        arty-a7-tp1-sim
    USES_TERMINAL
    VERBATIM
)

# Root tests default to the tool-free host suite. Give tests with extra
# prerequisites a suite label at registration. Nested simulator providers
# are discovered separately, after their sub-builds exist.
get_property(root_tests DIRECTORY PROPERTY TESTS)
foreach(test IN LISTS root_tests)
    get_property(labels TEST "${test}" PROPERTY LABELS)
    if(NOT labels)
        set_property(TEST "${test}" PROPERTY LABELS host)
    endif()
    # Short guest checks default to a minute. Longer budgets belong with
    # the workload. The suite audit also sees separately built simulators.
    get_property(bounded TEST "${test}" PROPERTY TIMEOUT SET)
    if(NOT bounded)
        foreach(label IN LISTS labels)
            if(label IN_LIST timed_labels)
                set_property(TEST "${test}" PROPERTY TIMEOUT 60)
                break()
            endif()
        endforeach()
    endif()
endforeach()
add_custom_target(
    check-host
    COMMAND
        "${CMAKE_CTEST_COMMAND}" --test-dir "${PROJECT_BINARY_DIR}" --output-on-failure
        --no-tests=error -L "${host_selection}"
    DEPENDS
        rd32-interpreter
        rd32-interpreter-test
        spi-lcd-test
        pin-script-test
        arty-clock-test
        button-stream-test
        console-drain-test
        doom-poc-test
        doom-stream-test
        heretic-span-test
        arty-samples-test
        arty-edges-test
        arty-memory-test
        arty-fuzz-test
    USES_TERMINAL
    VERBATIM
)
