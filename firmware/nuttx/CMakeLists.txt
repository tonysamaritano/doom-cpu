find_package(Python3 REQUIRED COMPONENTS Interpreter)
if(BUILD_TESTING)
    # Reuse the filter in native tests without pulling in the OS or its headers.
    add_library(button-stream-native INTERFACE)
    target_sources(button-stream-native INTERFACE boards/common/button_stream.c)
    target_include_directories(button-stream-native INTERFACE boards/common)
endif()
include(Release.cmake)
set(kconfig_bin "${DOOM_CPU_TOOLCHAIN_DIR}/nuttx/bin")
set(inputs "${CMAKE_CURRENT_SOURCE_DIR}/Inputs.cmake")
set(archives "${DOOM_CPU_DOWNLOAD_DIR}/${nuttx_os}" "${DOOM_CPU_DOWNLOAD_DIR}/${nuttx_apps}")
set(boot_work "${PROJECT_BINARY_DIR}/targets/nuttx-arty-a7-100t-boot")
# Check even warm cache hits. Ordinary host and RTL builds have no dependency here.
add_custom_target(
    nuttx-inputs
    COMMAND
        "${CMAKE_COMMAND}" "-DCACHE_DIR=${DOOM_CPU_DOWNLOAD_DIR}" "-DBIN_DIR=${kconfig_bin}"
        "-DPYTHON=${Python3_EXECUTABLE}" -P "${inputs}"
    VERBATIM
)
add_custom_target(
    nuttx-stage
    COMMAND
        "${Python3_EXECUTABLE}" -I -B "${CMAKE_CURRENT_SOURCE_DIR}/stage.py" "${boot_work}"
        ${archives}
    DEPENDS nuttx-inputs
    VERBATIM
)
set(profile rd32imd-console)
get_property(core GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.CORE")
get_property(soc_header GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.C_HEADER")
get_property(regions GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.REGIONS")
get_property(code_base GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.WINDOW.ROM0.BASE")
get_property(code_size GLOBAL PROPERTY "DOOM_CPU_SOC.${profile}.WINDOW.ROM0.SIZE")
file(CONFIGURE OUTPUT "${boot_work}/generated/rd32_soc.h" CONTENT "@soc_header@" @ONLY)
file(CONFIGURE OUTPUT "${boot_work}/generated/memory.ld" CONTENT "@regions@" @ONLY)
get_property(march GLOBAL PROPERTY "DOOM_CPU_SOC_CORE.${core}.MARCH")
if(CMAKE_OSX_SYSROOT)
    set(host_sdk -isysroot "${CMAKE_OSX_SYSROOT}")
endif()
# Preserve the flat OS link order. Pre-kernel tests use only four of these.
set(boot_libs
    arch/libarch.a
    binfmt/libbinfmt.a
    drivers/libdrivers.a
    fs/libfs.a
    libs/libc/libc.a
    mm/libmm.a
    sched/libsched.a
    boards/libboard.a
)
set(port_pattern "/lib(arch|board|sched|c)[.]a$")
set(port_libs ${boot_libs})
list(FILTER port_libs INCLUDE REGEX "${port_pattern}")
function(nuttx_variant suffix fragments)
    set(result "${boot_work}${suffix}")
    set(outputs "")
    foreach(library IN LISTS ARGN)
        cmake_path(GET library FILENAME filename)
        list(APPEND outputs "${result}/${filename}")
    endforeach()
    add_custom_target(
        nuttx-configure${suffix}
        COMMAND
            "${Python3_EXECUTABLE}" -I -B "${CMAKE_CURRENT_SOURCE_DIR}/configure.py" "${boot_work}"
            "${result}" "${fragments}" "${CMAKE_COMMAND}" "${CMAKE_C_COMPILER}" "${kconfig_bin}"
            "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin" "${march}" "${nuttx_version}"
            arty-a7-100t/configs/boot "${code_base}" "${code_size}" ${host_sdk}
        BYPRODUCTS "${result}/application.rsp"
        DEPENDS nuttx-stage clang llvm-archive-tools lld llvm-objcopy llvm-objdump
        VERBATIM
    )
    # Keep a single writer for the nested Ninja tree, even in parallel builds.
    add_custom_target(
        nuttx-libraries${suffix}
        COMMAND
            "${Python3_EXECUTABLE}" -I -B "${CMAKE_CURRENT_SOURCE_DIR}/build.py" "${result}"
            "${CMAKE_COMMAND}" "${kconfig_bin}" ${ARGN}
        BYPRODUCTS ${outputs}
        DEPENDS nuttx-configure${suffix}
        VERBATIM
    )
    set_property(TARGET nuttx-libraries${suffix} PROPERTY NUTTX_ARCHIVES "${outputs}")
endfunction()
nuttx_variant("" "polled.config;diagnostics.config" ${boot_libs})
nuttx_variant(-controls "polled.config;diagnostics.config;controls.config" ${boot_libs})
nuttx_variant(-serial "serial.config;diagnostics.config" ${boot_libs})
set(nsh_config "serial.config;diagnostics.config;nsh.config")
set(nsh_libs
    ${boot_libs}
    apps/libapps.a
    apps/system/nsh/libapps_nsh.a
    apps/system/nsh/libapps_sh.a
    apps/builtin/libapps_builtin.a
)
nuttx_variant(-nsh "${nsh_config}" ${nsh_libs})
nuttx_variant(-game "${nsh_config};controls.config;game.config" ${nsh_libs})
# The oversized argument test must reach the release error return past DEBUGASSERT.
nuttx_variant(-release polled.config ${port_libs})
foreach(lib IN ITEMS board arch)
    add_custom_target(${core}-nuttx-${lib} DEPENDS nuttx-libraries)
    set_target_properties(
        ${core}-nuttx-${lib}
        PROPERTIES DOOM_CPU_ARCHIVE "${boot_work}/lib${lib}.a" DOOM_CPU_C_OPTIONS ""
    )
endforeach()
# The root check-project runs every registered CTest. Keep downloads opt-in.
add_custom_target(
    check-nuttx
    COMMAND
        "${Python3_EXECUTABLE}" -I -B "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_inputs.py"
        "${CMAKE_COMMAND}" "${inputs}" "${DOOM_CPU_DOWNLOAD_DIR}"
        "${PROJECT_BINARY_DIR}/targets/nuttx-inputs"
    COMMAND
        "${Python3_EXECUTABLE}" -I -B "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_stage.py"
        "${CMAKE_CURRENT_SOURCE_DIR}" "${boot_work}" "${kconfig_bin}" ${archives}
    COMMAND
        "${Python3_EXECUTABLE}" -I -B "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_abi.py"
        "${boot_work}"
    DEPENDS nuttx-configure
    VERBATIM
)
add_custom_target(
    check-nuttx-game-config
    COMMAND
        "${Python3_EXECUTABLE}" -I -B
        "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_game_config.py" "${boot_work}-game"
    DEPENDS nuttx-libraries-game
    VERBATIM
)
add_dependencies(check-nuttx check-nuttx-game-config)
function(nuttx_sim_test name marker steps cycles)
    cmake_parse_arguments(PARSE_ARGV 4 test "" "IMAGE" "")
    if(NOT test_IMAGE)
        set(test_IMAGE "${name}")
    endif()
    get_target_property(image nuttx-${test_IMAGE} DOOM_CPU_FIRMWARE_ROM)
    set(sim_dir "${PROJECT_BINARY_DIR}/targets")
    if(name STREQUAL "fault")
        set(checker halt)
    elseif(name STREQUAL "registers")
        set(checker registers)
    elseif(name MATCHES "^(boot|serial|nsh)(-|$)")
        set(checker "${CMAKE_MATCH_1}")
        set(check_args
            "${name}"
            "${nuttx_version}"
            "${code_base}"
            "${code_size}"
            "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
            "${image}"
        )
    elseif(name MATCHES "^reject-(.+)$")
        set(checker reject)
        set(check_args
            "${CMAKE_MATCH_1}"
            "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump"
            "${image}"
        )
    endif()
    if(checker)
        set(check_output
            "${Python3_EXECUTABLE}"
            -I
            -B
            "${PROJECT_SOURCE_DIR}/tests/firmware/check_nuttx_${checker}.py"
            ${check_args}
        )
    endif()
    add_custom_target(
        check-nuttx-${name}
        COMMAND
            ${check_output} "$<TARGET_FILE:rd32-interpreter>" --profile "${profile}" --max-steps
            ${steps} --stop-on-line "${marker}" "${image}"
        COMMAND
            ${check_output} "${CMAKE_COMMAND}" -E chdir "${sim_dir}/arty-game-rom"
            "${sim_dir}/arty-console-sim/app/arty_game_sim" --console "${image}" --stop-on-line
            "${marker}" --cycles ${cycles}
        DEPENDS nuttx-${test_IMAGE} rd32-interpreter arty-console-sim arty-game-rom
        VERBATIM
    )
    add_dependencies(check-nuttx check-nuttx-${name})
endfunction()
function(nuttx_guest_test name library marker)
    doom_cpu_add_firmware_image(
        nuttx-${name}
        PROFILE ${profile}
        STARTUP OWN
        SOURCES "${PROJECT_SOURCE_DIR}/tests/firmware/nuttx_${name}.S"
        LIBRARIES nuttx-${library} ${ARGN}
    )
    nuttx_sim_test("${name}" "${marker}" 2000000 5000000)
endfunction()
set(report_ok CONSOLE UART_TX ASM_INCLUDES "${PROJECT_SOURCE_DIR}/tests/firmware/report_ok.inc")
nuttx_guest_test(uart board UARTOK)
nuttx_guest_test(delay board OK ${report_ok})
nuttx_guest_test(snapshot arch OK ${report_ok})
nuttx_guest_test(registers arch OK nuttx-board ${report_ok})
set(boot_script "${CMAKE_CURRENT_SOURCE_DIR}/arch/rd32i/src/boot.ld")
set(boot_flags --orphan-handling=error)
set(boot_link LINKER_SCRIPT "${boot_script}" LINK_OPTIONS ${boot_flags})
nuttx_guest_test(start arch OK ${report_ok} ${boot_link})
nuttx_guest_test(trap arch OK ${report_ok} ${boot_link})
nuttx_guest_test(fault arch UNREACHABLE ${boot_link})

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
    cmake_parse_arguments(PARSE_ARGV 5 test "KERNEL;APPS_INIT" "APPLICATION" "ASM;INCLUDES")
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
    nuttx_sim_test("${name}" "${marker}" ${steps} ${cycles})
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
        KERNEL
        --wrap=_assert
        "--defsym=boot_action=${startup}"
        "--defsym=task_action=${task}"
        ${run_UNPARSED_ARGUMENTS}
    )
endfunction()
function(nuttx_serial_test name)
    nuttx_kernel_object("${name}" "-serial")
    nuttx_kernel_image("${name}" "${name}" 8000000 190000000 OK KERNEL ${ARGN})
endfunction()
nuttx_serial_test(serial)
nuttx_kernel_image(serial-large serial 8000000 190000000 OK KERNEL --undefined=serial_padding)
nuttx_kernel_image(
    serial-registration
    serial
    8000000
    190000000
    "Console registration failed"
    KERNEL
    --wrap=uart_register
)
nuttx_serial_test(serial-driver --wrap=uart_register --wrap=irq_attach --wrap=uart_datareceived)
nuttx_serial_test(serial-errors)
nuttx_serial_test(serial-ring)
# Keep the last response on the wire long enough for readline to queue
# the next prompt and its VT100 erase sequence before the stop byte.
set(nsh_marker NSH-session-complete)
set(nsh_hooks --wrap=readline_fd --wrap=_exit)
# Start reading before the last slot fills on a continuous 8N1 stream.
math(EXPR wire_budget "(${CACHED_CONSOLE_RX_DEPTH} - 1) * 10 * ${CACHED_UART_CLKS_PER_BIT}")
set(game_hooks ${nsh_hooks} --wrap=task_spawn)
set(game_link "${boot_flags};--gc-sections;${game_hooks};--defsym=__handoff_clocks=${wire_budget}")
set_target_properties(
    nuttx-libraries-game
    PROPERTIES
        NUTTX_PROFILE "${profile}"
        NUTTX_VERSION "${nuttx_version}"
        NUTTX_FLAGS "${boot_work}-game/application.rsp"
        NUTTX_SCRIPT "${boot_script}"
        NUTTX_LINK_OPTIONS "${game_link}"
        NUTTX_HANDOFF "${nuttx_version};${code_base};${code_size}"
        NUTTX_NSH_MARKER "${nsh_marker}"
)
nuttx_kernel_image(nsh nsh 12000000 210000000 "${nsh_marker}" APPS_INIT ${nsh_hooks})
# Waiting 200 ms for surviving writers costs 13M steps at idle.
nuttx_sim_test(nsh-writers "${nsh_marker}" 22000000 210000000 IMAGE nsh)
nuttx_sim_test(nsh-reset "${nsh_marker}" 12000000 360000000 IMAGE nsh)
function(nuttx_nsh_fixture name)
    nuttx_kernel_object("${name}" "-nsh")
    nuttx_kernel_image(
        "${name}"
        "${name}"
        12000000
        210000000
        "${nsh_marker}"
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
    nuttx_sim_test(nsh-game-${mode} "${nsh_marker}" 31000000 230000000 IMAGE nsh-game)
endforeach()
nuttx_kernel_object(serial-load "-serial")
nuttx_kernel_image(serial-load serial-load 85000000 360000000 OK KERNEL)
nuttx_kernel_object(serial-deadline "-serial")
nuttx_kernel_image(
    serial-deadline
    serial-deadline
    60000000
    310000000
    OK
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
