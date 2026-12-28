# Included in the port directory to reuse its release variants and link flags.
set(test_driver "${Python3_EXECUTABLE}" -I -B)
set(checks "${PROJECT_SOURCE_DIR}/tests/firmware")
set(check_inputs
    ${test_driver}
    "${checks}/check_nuttx_inputs.py"
    "${CMAKE_COMMAND}"
    "${inputs}"
    "${DOOM_CPU_DOWNLOAD_DIR}"
    "${PROJECT_BINARY_DIR}/targets/nuttx-inputs"
)
set(check_stage
    ${test_driver}
    "${checks}/check_nuttx_stage.py"
    "${CMAKE_CURRENT_SOURCE_DIR}"
    "${boot_work}"
    "${kconfig_bin}"
    ${archives}
)
set(check_abi ${test_driver} "${checks}/check_nuttx_abi.py" "${boot_work}")
set(check_game_config ${test_driver} "${checks}/check_nuttx_game_config.py" "${boot_work}-game")
add_custom_target(
    check-nuttx
    COMMAND ${check_inputs}
    COMMAND ${check_stage}
    COMMAND ${check_abi}
    DEPENDS nuttx-configure
    VERBATIM
)
add_custom_target(
    check-nuttx-game-config
    COMMAND ${check_game_config}
    DEPENDS nuttx-libraries-game
    VERBATIM
)
add_dependencies(check-nuttx check-nuttx-game-config)
nuttx_register(nuttx-inputs nuttx 180 COMMAND ${check_inputs})
nuttx_register(nuttx-stage nuttx 180 COMMAND ${check_stage})
nuttx_register(nuttx-abi nuttx 60 COMMAND ${check_abi})
nuttx_register(nuttx-game-config nuttx 60 COMMAND ${check_game_config})
get_target_property(telnet_image nuttx-telnet DOOM_CPU_FIRMWARE_ROM)
set(telnet_check
    ${test_driver}
    "${checks}/check_nuttx_telnet.py"
    "${PROJECT_BINARY_DIR}/targets"
    "${telnet_image}"
    "${nuttx_version}"
)
set(telnet_inputs nuttx-telnet arty-console-net-sim arty-console-preload-rom)
add_custom_target(check-nuttx-telnet COMMAND ${telnet_check} DEPENDS ${telnet_inputs} VERBATIM)
nuttx_register(nuttx-telnet-rtl nuttx-rtl 1560 COMMAND ${telnet_check} CI_INPUTS ${telnet_inputs})
get_target_property(net_slot arty-flash-net-slot ARTY_FLASH_SLOT)
set(net_boot_check ${telnet_check} "${net_slot}")
set(net_boot_inputs arty-flash-net-slot arty-flash-net-sim arty-flash-net-rom)
add_custom_target(
    check-nuttx-flash-net
    COMMAND ${net_boot_check}
    DEPENDS ${net_boot_inputs}
    VERBATIM
)
nuttx_register(
    nuttx-flash-net-rtl
    nuttx-rtl
    1260
    COMMAND ${net_boot_check}
    CI_INPUTS ${net_boot_inputs}
)
if(TARGET nuttx-test-inputs)
    add_dependencies(nuttx-interpreter-inputs nuttx-configure nuttx-libraries-game rd32-interpreter)
    add_dependencies(nuttx-test-inputs arty-console-sim arty-game-rom)
endif()

function(
    nuttx_sim_test
    name
    checker
    marker
    steps
    cycles
)
    cmake_parse_arguments(PARSE_ARGV 5 test "" "IMAGE;CASE" "")
    if(NOT test_IMAGE)
        set(test_IMAGE "${name}")
    endif()
    get_target_property(image nuttx-${test_IMAGE} DOOM_CPU_FIRMWARE_ROM)
    set(sim_dir "${PROJECT_BINARY_DIR}/targets")
    set(check_args "")
    set(check_output "")
    if(checker STREQUAL "boot" OR checker STREQUAL "serial" OR checker STREQUAL "nsh")
        set(check_args
            "${name}"
            "${nuttx_version}"
            "${code_base}"
            "${code_size}"
            "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
            "${image}"
        )
    elseif(checker STREQUAL "reject")
        set(check_args "${test_CASE}" "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump" "${image}")
    endif()
    if(checker)
        set(check_output ${test_driver} "${checks}/check_nuttx_${checker}.py" ${check_args})
    endif()
    set(interpreter
        ${check_output}
        "$<TARGET_FILE:rd32-interpreter>"
        --profile
        "${profile}"
        --max-steps
        ${steps}
        --stop-on-line
        "${marker}"
        "${image}"
    )
    set(rtl
        ${check_output}
        "${CMAKE_COMMAND}"
        -E
        chdir
        "${sim_dir}/arty-game-rom"
        "${sim_dir}/arty-console-sim/app/arty_game_sim"
        --console
        "${image}"
        --stop-on-line
        "${marker}"
        --cycles
        ${cycles}
    )
    # A pair can write the same UART dialog. Other cases may run in parallel.
    nuttx_register(
        nuttx-${name}
        nuttx
        60
        PROPERTIES RESOURCE_LOCK nuttx-${name}
        COMMAND ${interpreter}
    )
    nuttx_register(
        nuttx-${name}-rtl
        nuttx-rtl
        900
        PROPERTIES RESOURCE_LOCK nuttx-${name}
        COMMAND ${rtl}
    )
    if(TARGET nuttx-interpreter-inputs)
        add_dependencies(nuttx-interpreter-inputs nuttx-${test_IMAGE})
    endif()
    add_custom_target(
        check-nuttx-${name}
        COMMAND ${interpreter}
        COMMAND ${rtl}
        DEPENDS nuttx-${test_IMAGE} rd32-interpreter arty-console-sim arty-game-rom
        VERBATIM
    )
    add_dependencies(check-nuttx check-nuttx-${name})
endfunction()
function(nuttx_guest_test name library marker)
    cmake_parse_arguments(PARSE_ARGV 3 test "" "CHECKER" "")
    doom_cpu_add_firmware_image(
        nuttx-${name}
        PROFILE ${profile}
        STARTUP OWN
        SOURCES "${PROJECT_SOURCE_DIR}/tests/firmware/nuttx_${name}.S"
        LIBRARIES nuttx-${library} ${test_UNPARSED_ARGUMENTS}
    )
    nuttx_sim_test("${name}" "${test_CHECKER}" "${marker}" 2000000 5000000)
endfunction()
set(report_ok CONSOLE UART_TX ASM_INCLUDES "${PROJECT_SOURCE_DIR}/tests/firmware/report_ok.inc")
nuttx_guest_test(uart board UARTOK)
nuttx_guest_test(delay board OK ${report_ok})
nuttx_guest_test(snapshot arch OK ${report_ok})
nuttx_guest_test(registers arch OK CHECKER registers nuttx-board ${report_ok})
set(boot_link LINKER_SCRIPT "${boot_script}" LINK_OPTIONS ${boot_flags})
nuttx_guest_test(start arch OK ${report_ok} ${boot_link})
nuttx_guest_test(trap arch OK ${report_ok} ${boot_link})
nuttx_guest_test(fault arch UNREACHABLE CHECKER halt ${boot_link})

# Kernel fixtures use the real TCB layout and scheduler helpers from the
# configured release. Compile with its flags and link only reachable routines.
function(nuttx_kernel_object name suffix)
    cmake_parse_arguments(PARSE_ARGV 2 obj "" "SOURCE" "")
    if(NOT obj_SOURCE)
        set(obj_SOURCE "${name}")
    endif()
    set(result "${boot_work}${suffix}")
    set(target "nuttx-${name}")
    set(output "${PROJECT_BINARY_DIR}/targets/${target}")
    file(MAKE_DIRECTORY "${output}")
    add_custom_target(
        ${target}-object
        COMMAND
            "${Python3_EXECUTABLE}" -I -B "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_abi.py"
            "${result}" "${PROJECT_SOURCE_DIR}/tests/firmware/nuttx_${obj_SOURCE}.c"
            "${output}/test.o" ${obj_UNPARSED_ARGUMENTS}
        BYPRODUCTS "${output}/test.o"
        DEPENDS nuttx-libraries${suffix}
        VERBATIM
    )
    get_target_property(libraries nuttx-libraries${suffix} NUTTX_ARCHIVES)
    set_property(TARGET ${target}-object PROPERTY NUTTX_ARCHIVES "${libraries}")
    set_property(TARGET ${target}-object PROPERTY NUTTX_VARIANT "${suffix}")
endfunction()
function(
    nuttx_kernel_image
    name
    source
    steps
    cycles
    marker
)
    cmake_parse_arguments(
        PARSE_ARGV 5
        test
        "KERNEL;APPS_INIT"
        "APPLICATION;CHECKER;CASE"
        "ASM;INCLUDES"
    )
    set(target "nuttx-${name}")
    set(output "${PROJECT_BINARY_DIR}/targets/${target}")
    file(CONFIGURE OUTPUT "${output}/memory.ld" CONTENT "@regions@" @ONLY)
    if(test_APPS_INIT)
        # The release supplies the entry point. No fixture object in this image.
        set(test_KERNEL TRUE)
        set(provider nuttx-libraries-${source})
        set(objects "")
    else()
        set(provider nuttx-${source}-object)
        set(objects "${PROJECT_BINARY_DIR}/targets/nuttx-${source}/test.o")
    endif()
    get_target_property(libraries ${provider} NUTTX_ARCHIVES)
    set(inputs ${provider})
    if(test_KERNEL)
        file(CONFIGURE OUTPUT "${output}/soc.h" CONTENT "@soc_header@" @ONLY)
    endif()
    if(test_APPLICATION)
        get_target_property(variant ${provider} NUTTX_VARIANT)
        nuttx_kernel_object("${test_APPLICATION}" "${variant}" "${output}" ${test_INCLUDES})
        list(APPEND objects "${PROJECT_BINARY_DIR}/targets/nuttx-${test_APPLICATION}/test.o")
        list(APPEND inputs nuttx-${test_APPLICATION}-object)
    endif()
    if(test_ASM)
        get_property(asm_symbols GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.ASM")
        file(CONFIGURE OUTPUT "${output}/soc.inc" CONTENT "@asm_symbols@" @ONLY)
        foreach(source_file IN LISTS test_ASM)
            doom_cpu_assemble_object(
                "${source_file}"
                "${PROJECT_SOURCE_DIR}/tests/firmware/${source_file}"
                "${output}"
                ""
            )
            list(APPEND objects "${output}/${source_file}.o")
        endforeach()
        list(APPEND inputs llvm-mc)
    endif()
    set(flags "")
    if(test_KERNEL)
        list(APPEND libraries "${rd32i_builtins_archive}")
        add_dependencies(${provider} rd32i-builtins)
    else()
        # Pre-kernel fixtures replace nx_start and link only the port subset.
        list(FILTER libraries INCLUDE REGEX "${port_pattern}")
        list(APPEND flags --wrap=nx_start)
    endif()
    doom_cpu_link_rom(
        "${target}"
        "${output}"
        "${boot_script}"
        INPUTS ${objects} ${libraries}
        OPTIONS ${boot_flags} --gc-sections ${flags} ${test_UNPARSED_ARGUMENTS}
    )
    add_custom_target(${target} DEPENDS "${output}/${target}.bin")
    add_dependencies(${target} ${inputs})
    set_property(TARGET ${target} PROPERTY DOOM_CPU_FIRMWARE_ROM "${output}/${target}.bin")
    set(case_arg "")
    if(test_CASE)
        set(case_arg CASE "${test_CASE}")
    endif()
    nuttx_sim_test("${name}" "${test_CHECKER}" "${marker}" ${steps} ${cycles} ${case_arg})
endfunction()
function(nuttx_kernel_test name suffix)
    nuttx_kernel_object("${name}" "${suffix}")
    nuttx_kernel_image("${name}" "${name}" 2000000 16000000 OK ${ARGN})
endfunction()
nuttx_kernel_test(stack -release)
nuttx_kernel_test(irq "" --wrap=rd32_dispatch)
nuttx_kernel_test(dispatch "")
nuttx_kernel_test(exit "" --wrap=nxtask_exit --wrap=nxsched_switch_context)
nuttx_kernel_test(signal "")
nuttx_kernel_test(tick "")
nuttx_kernel_object(game-memory "-game")
nuttx_kernel_image(game-memory game-memory 6000000 100000000 OK KERNEL --wrap=nx_start)
nuttx_kernel_object(game-strings "-game")
nuttx_kernel_image(game-strings game-strings 16000000 150000000 OK KERNEL --wrap=nx_start)

# Compile once. Each guest ends on its first rejected trap.
nuttx_kernel_object(reject "")
add_custom_target(check-nuttx-reject)
nuttx_kernel_test(signal-bounds "" --wrap=__assert)
add_dependencies(check-nuttx-reject check-nuttx-signal-bounds)
foreach(
    case
    IN
    ITEMS resume request restore number site word cause bounds sp load teardown
)
    nuttx_kernel_image(
        "reject-${case}"
        reject
        2000000
        16000000
        REJECTED
        CHECKER reject
        CASE "${case}"
        --wrap=nxtask_exit
        "--defsym=selected_fault=reject_${case}"
    )
    add_dependencies(check-nuttx-reject check-nuttx-reject-${case})
endforeach()

nuttx_kernel_object(boot "")
function(nuttx_boot_test name startup task)
    cmake_parse_arguments(PARSE_ARGV 3 run "" "STEPS;CYCLES;VARIANT" "")
    if(run_VARIANT AND NOT TARGET nuttx-boot${run_VARIANT}-object)
        nuttx_kernel_object("boot${run_VARIANT}" "${run_VARIANT}" SOURCE boot)
    endif()
    if(NOT run_STEPS)
        set(run_STEPS 4000000)
    endif()
    if(NOT run_CYCLES)
        set(run_CYCLES 144000000)
    endif()
    nuttx_kernel_image(
        "${name}"
        "boot${run_VARIANT}"
        ${run_STEPS}
        ${run_CYCLES}
        OK
        CHECKER boot
        KERNEL
        --wrap=_assert
        "--defsym=boot_action=${startup}"
        "--defsym=task_action=${task}"
        ${run_UNPARSED_ARGUMENTS}
    )
endfunction()
function(nuttx_serial_test name)
    nuttx_kernel_object("${name}" "-serial")
    nuttx_kernel_image("${name}" "${name}" 8000000 190000000 OK CHECKER serial KERNEL ${ARGN})
endfunction()
nuttx_serial_test(serial)
nuttx_kernel_image(
    serial-large
    serial
    8000000
    190000000
    OK
    CHECKER serial
    KERNEL
    --undefined=serial_padding
)
nuttx_kernel_image(
    serial-registration
    serial
    8000000
    190000000
    "Console registration failed"
    CHECKER serial
    KERNEL
    --wrap=uart_register
)
nuttx_serial_test(serial-driver --wrap=uart_register --wrap=irq_attach --wrap=uart_datareceived)
nuttx_serial_test(serial-errors)
nuttx_serial_test(serial-ring)
nuttx_kernel_image(nsh nsh 12000000 210000000 "${nsh_marker}" CHECKER nsh APPS_INIT ${nsh_hooks})
# Waiting 200 ms for surviving writers costs 13M steps at idle.
nuttx_sim_test(nsh-writers nsh "${nsh_marker}" 22000000 210000000 IMAGE nsh)
nuttx_sim_test(nsh-reset nsh "${nsh_marker}" 12000000 360000000 IMAGE nsh)
function(nuttx_nsh_fixture name)
    nuttx_kernel_object("${name}" "-nsh")
    nuttx_kernel_image(
        "${name}"
        "${name}"
        12000000
        210000000
        "${nsh_marker}"
        CHECKER nsh
        KERNEL
        ${nsh_hooks}
        ${ARGN}
    )
endfunction()
nuttx_nsh_fixture(nsh-stack --wrap=up_initial_state --wrap=up_release_stack --wrap=cmd_uptime)
nuttx_nsh_fixture(nsh-assert --wrap=cmd_sleep)
nuttx_kernel_object(
    nsh-game
    "-game"
    "${CMAKE_CURRENT_SOURCE_DIR}/apps"
    "${PROJECT_BINARY_DIR}/targets/nuttx-nsh-game"
)
nuttx_kernel_image(
    nsh-game
    nsh-game
    31000000
    230000000
    "${nsh_marker}"
    CHECKER nsh
    KERNEL
    ${game_hooks}
    --wrap=cmd_uptime
    --wrap=up_use_stack
    --wrap=posix_spawnattr_setstackaddr
)
foreach(
    mode
    IN
    ITEMS error return startup playing retry missing guard guard-high deep
)
    nuttx_sim_test(nsh-game-${mode} nsh "${nsh_marker}" 31000000 230000000 IMAGE nsh-game)
endforeach()
nuttx_kernel_object(serial-load "-serial")
nuttx_kernel_image(serial-load serial-load 85000000 360000000 OK CHECKER serial KERNEL)
nuttx_kernel_object(serial-deadline "-serial")
nuttx_kernel_image(
    serial-deadline
    serial-deadline
    60000000
    310000000
    OK
    CHECKER serial
    KERNEL
    --wrap=up_enable_irq
    ASM nuttx_displace.S
)
nuttx_boot_test(boot boot_continue awake)
nuttx_boot_test(boot-panic boot_panic awake)
nuttx_boot_test(boot-task-panic boot_continue boot_panic)
nuttx_boot_test(boot-fault boot_continue bad_load)
nuttx_boot_test(boot-signals boot_continue test_signals APPLICATION boot-signals)
nuttx_boot_test(
    boot-lifetime
    boot_continue
    test_lifetime
    APPLICATION
    boot-lifetime
    --wrap=mm_free
    STEPS 40000000
    CYCLES 550000000
)
nuttx_boot_test(
    boot-preempt
    boot_continue
    test_preempt
    APPLICATION
    boot-preempt
    --wrap=irq_attach
    ASM
    nuttx_preempt.S
    STEPS 20000000
    CYCLES 240000000
)
nuttx_boot_test(boot-critical boot_continue test_critical APPLICATION boot-critical STEPS 8000000)
nuttx_boot_test(
    boot-controls
    boot_continue
    test_controls
    VARIANT -controls
    APPLICATION
    controls
    --wrap=button_stream_sample
    STEPS 16000000
    CYCLES 175000000
)
nuttx_boot_test(
    boot-game-clock
    boot_continue
    test_game_clock
    APPLICATION
    boot-game-clock
    INCLUDES
    "${CMAKE_CURRENT_SOURCE_DIR}/boards/common"
    STEPS 24000000
    CYCLES 180000000
)
nuttx_boot_test(
    boot-irq-race
    boot_continue
    test_irq_race
    APPLICATION
    boot-irq-race
    ASM
    nuttx_irq_race.S
    STEPS 12000000
    CYCLES 170000000
)
nuttx_boot_test(
    boot-handoff
    boot_continue
    test_handoff
    APPLICATION
    boot-handoff
    ASM
    nuttx_displace.S
    CYCLES 250000000
)
nuttx_boot_test(
    boot-idle
    boot_continue
    test_idle
    APPLICATION
    boot-idle
    ASM
    nuttx_fixed.S
    nuttx_displace.S
    STEPS 34000000
    CYCLES 270000000
)
nuttx_boot_test(
    boot-load
    boot_continue
    test_load
    APPLICATION
    boot-load
    INCLUDES
    "${PROJECT_SOURCE_DIR}/firmware/platforms/tp1"
    "${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}"
    STEPS 230000000
    CYCLES 380000000
)
