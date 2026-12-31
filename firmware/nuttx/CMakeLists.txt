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
file(CONFIGURE OUTPUT "${boot_work}/release.txt" CONTENT "@nuttx_version@\n" @ONLY)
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
    set(generated "${boot_work}/generated")
    if(suffix MATCHES "^-(telnet|stream|storage)$")
        set(generated "${result}/generated")
        set(net_view rd32imd-console-net)
        if(NOT suffix STREQUAL "-telnet")
            set(net_view rd32imd-console${suffix})
        endif()
        get_property(net_header GLOBAL PROPERTY DOOM_CPU_SOC.${net_view}.C_HEADER)
        get_property(net_regions GLOBAL PROPERTY DOOM_CPU_SOC.${net_view}.REGIONS)
        if(NOT net_regions STREQUAL regions)
            message(FATAL_ERROR "Network console and UART guest memory regions disagree")
        endif()
        file(CONFIGURE OUTPUT "${generated}/rd32_soc.h" CONTENT "@net_header@" @ONLY)
    endif()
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
            arty-a7-100t/configs/boot "${generated}" "${code_base}" "${code_size}" ${host_sdk}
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
set(shell_files "files.config")
set(nsh_libs
    ${boot_libs}
    apps/libapps.a
    apps/system/nsh/libapps_nsh.a
    apps/system/nsh/libapps_sh.a
    apps/builtin/libapps_builtin.a
)
nuttx_variant(-nsh "${nsh_config}" ${nsh_libs})
set(net_libs ${nsh_libs} net/libnet.a apps/system/telnetd/libapps_telnetd.a)
nuttx_variant(-telnet "${nsh_config};${shell_files};telnet.config" ${net_libs})
nuttx_variant(
    -stream
    "${nsh_config};${shell_files};telnet.config;controls.config;game.config"
    ${net_libs}
)
nuttx_variant(
    -storage
    "${nsh_config};${shell_files};telnet.config;controls.config;game.config;storage.config"
    ${net_libs}
)
nuttx_variant(-game "${nsh_config};${shell_files};controls.config;game.config" ${nsh_libs})
# The oversized argument test must reach the release error return past DEBUGASSERT.
nuttx_variant(-release polled.config ${port_libs})
foreach(lib IN ITEMS board arch)
    add_custom_target(${core}-nuttx-${lib} DEPENDS nuttx-libraries)
    set_target_properties(
        ${core}-nuttx-${lib}
        PROPERTIES DOOM_CPU_ARCHIVE "${boot_work}/lib${lib}.a" DOOM_CPU_C_OPTIONS ""
    )
endforeach()

set(boot_script "${CMAKE_CURRENT_SOURCE_DIR}/arch/rd32i/src/boot.ld")
set(boot_flags --orphan-handling=error)
# Keep the last response on the wire long enough for readline to queue
# the next prompt and its VT100 erase sequence before the stop byte.
set(nsh_marker NSH-session-complete)
set(nsh_hooks --wrap=readline_fd --wrap=_exit)
# Start reading before the last slot fills on a continuous 8N1 stream.
set(game_hooks ${nsh_hooks} --wrap=task_spawn)
foreach(variant IN ITEMS game stream storage)
    set(depth ${CACHED_CONSOLE_RX_DEPTH})
    set(game_profile ${profile})
    if(NOT variant STREQUAL "game")
        set(depth ${CACHED_STREAM_RX_DEPTH})
        set(game_profile rd32imd-console-${variant})
    endif()
    math(EXPR wire_budget "(${depth} - 1) * 10 * ${CACHED_UART_CLKS_PER_BIT}")
    set(game_link
        "${boot_flags};--gc-sections;${game_hooks};--defsym=__handoff_clocks=${wire_budget}"
    )
    set_target_properties(
        nuttx-libraries-${variant}
        PROPERTIES
            NUTTX_PROFILE "${game_profile}"
            NUTTX_VERSION "${nuttx_version}"
            NUTTX_FLAGS "${boot_work}-${variant}/application.rsp"
            NUTTX_SCRIPT "${boot_script}"
            NUTTX_LINK_OPTIONS "${game_link}"
            NUTTX_HANDOFF "${nuttx_version};${code_base};${code_size}"
            NUTTX_NSH_MARKER "${nsh_marker}"
    )
endforeach()

# Both loaders consume the same flat image as the UART uploader.
function(arty_boot_slot name target guest limit)
    set(dir "${PROJECT_BINARY_DIR}/targets/${name}")
    set(slot "${dir}/slot.bin")
    set(tools "${PROJECT_SOURCE_DIR}/tools/arty")
    add_custom_command(
        OUTPUT "${slot}"
        COMMAND "${CMAKE_COMMAND}" -E make_directory "${dir}"
        COMMAND
            "${Python3_EXECUTABLE}" -B "${tools}/flash.py" "${guest}" "${slot}"
            "${ARTY_FLASH_MAGIC}" "${limit}"
        DEPENDS "${tools}/flash.py" "${tools}/pixels.py" "${guest}"
        VERBATIM
    )
    add_custom_target(${name} DEPENDS "${slot}")
    add_dependencies(${name} ${target})
    set_property(TARGET ${name} PROPERTY ARTY_FLASH_SLOT "${slot}")
endfunction()

# The standalone network shell has a separate boot slot from the game.
block()
    set(target nuttx-telnet)
    set(output "${PROJECT_BINARY_DIR}/targets/${target}")
    set(provider nuttx-libraries-telnet)
    get_target_property(libraries ${provider} NUTTX_ARCHIVES)
    file(CONFIGURE OUTPUT "${output}/memory.ld" CONTENT "@regions@" @ONLY)
    doom_cpu_link_rom(
        "${target}"
        "${output}"
        "${boot_script}"
        INPUTS ${libraries} "${rd32i_builtins_archive}"
        OPTIONS ${boot_flags} --gc-sections ${nsh_hooks}
    )
    add_dependencies(${provider} rd32i-builtins)
    add_custom_target(${target} DEPENDS "${output}/${target}.bin")
    add_dependencies(${target} ${provider})
    set_property(TARGET ${target} PROPERTY DOOM_CPU_FIRMWARE_ROM "${output}/${target}.bin")
    arty_boot_slot(arty-flash-net-slot ${target} "${output}/${target}.bin" ${ARTY_NET_FLASH_LIMIT})
endblock()
include("${PROJECT_SOURCE_DIR}/tests/firmware/NuttX.cmake")
