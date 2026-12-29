include("${PROJECT_SOURCE_DIR}/tests/firmware/NuttXDoom.cmake")
option(DOOM_CPU_TBT_LAUNCHER "Build the optional NuttX console launcher" OFF)
set(DOOM_CPU_TBT_UI "UAC" CACHE STRING "DOOM OS launcher interface")
set_property(CACHE DOOM_CPU_TBT_UI PROPERTY STRINGS UAC FOUNDRY CLASSIC)
if(NOT DOOM_CPU_TBT_UI MATCHES "^(UAC|FOUNDRY|CLASSIC)$")
    message(FATAL_ERROR "DOOM_CPU_TBT_UI must be UAC, FOUNDRY or CLASSIC")
endif()
if(DOOM_CPU_TBT_CLASSIC OR DOOM_CPU_TBT_FOUNDRY)
    message(FATAL_ERROR "Replace the legacy launcher switches with DOOM_CPU_TBT_UI")
endif()

# Each front end must leave the deferred game state alone until launch.
function(nuttx_game_image target output provider heap)
    add_custom_target(
        ${target}
        COMMAND
            "${Python3_EXECUTABLE}" -I -B "${PROJECT_SOURCE_DIR}/firmware/nuttx/check_deferred.py"
            --heap "${heap}" "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin/llvm-objdump" ${ARGN}
        DEPENDS "${output}/${target}.bin"
        VERBATIM
    )
    add_dependencies(${target} ${provider} rd32i-builtins llvm-mc doomgeneric-wad)
    set_property(TARGET ${target} PROPERTY DOOM_CPU_FIRMWARE_ROM "${output}/${target}.bin")
endfunction()

# The launcher and standalone games use the same renderer and platform list.
function(compile_nuttx_game dir)
    set(objects ${stock})
    list(APPEND options ${ARGN})
    foreach(source IN LISTS sources platform)
        cmake_path(GET source STEM name)
        string(APPEND name ".deferred")
        set(warnings ${doomgeneric_guest_warnings})
        if(source IN_LIST platform)
            set(warnings "")
            cmake_path(ABSOLUTE_PATH source)
        endif()
        doom_cpu_compile_source(
            "${name}"
            "${source}"
            "${dir}"
            O2
            OPTIONS ${options} ${warnings}
            DEPENDS
                ${provider}
                "${FLAGS}"
                "${output}/soc.h"
                "${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}/texel_pipeline_v1_regs.h"
        )
        list(APPEND objects "${dir}/${name}.o")
    endforeach()
    set(objects ${objects} PARENT_SCOPE)
endfunction()

# The game image shares NSH's kernel, startup and libraries. Only this
# application target pulls in the renderer and the shareware data.
function(add_nuttx_doom target PROFILE variant)
    set(provider nuttx-libraries-${variant})
    foreach(
        key
        IN
        ITEMS FLAGS SCRIPT LINK_OPTIONS ARCHIVES VERSION
    )
        get_target_property(${key} ${provider} NUTTX_${key})
    endforeach()
    get_target_property(kernel ${provider} NUTTX_PROFILE)
    foreach(key IN ITEMS CORE REGIONS)
        get_property(base GLOBAL PROPERTY "DOOM_CPU_SOC.${kernel}.${key}")
        get_property(game GLOBAL PROPERTY "DOOM_CPU_SOC.${PROFILE}.${key}")
        if(NOT game STREQUAL base)
            message(FATAL_ERROR "${PROFILE} and ${kernel} disagree on ${key}")
        endif()
    endforeach()
    get_property(instances GLOBAL PROPERTY "DOOM_CPU_SOC.${PROFILE}.INSTANCES")
    set(output "${PROJECT_BINARY_DIR}/targets/${target}")
    get_property(regions GLOBAL PROPERTY "DOOM_CPU_SOC.${PROFILE}.REGIONS")
    get_property(header GLOBAL PROPERTY "DOOM_CPU_SOC.${PROFILE}.C_HEADER")
    get_property(symbols GLOBAL PROPERTY "DOOM_CPU_SOC.${PROFILE}.ASM")
    get_property(graphics GLOBAL PROPERTY "DOOM_CPU_SOC.${PROFILE}.WINDOW.GRAPHICS.BASE")
    file(CONFIGURE OUTPUT "${output}/memory.ld" CONTENT "@regions@" @ONLY)
    file(CONFIGURE OUTPUT "${output}/soc.h" CONTENT "@header@" @ONLY)
    file(CONFIGURE OUTPUT "${output}/soc.inc" CONTENT "@symbols@" @ONLY)
    doom_cpu_assemble_object(
        wad
        "${CMAKE_CURRENT_SOURCE_DIR}/wad.S"
        "${output}"
        ""
        "${doomgeneric_wad}"
    )
    set(stock "${output}/wad.o")

    set(sources ${demo1_tp1_sources})
    list(REMOVE_ITEM sources "${engine}/i_input.c" "${engine}/i_timer.c" "${engine}/i_system.c")
    doomgeneric_prepare("${engine}/i_system.c" "${output}/i_system.c")
    list(APPEND sources "${input_source}" "${output}/i_system.c")
    set(options
        "@${FLAGS}"
        "-I${output}"
        "-I${engine}"
        "-I${CMAKE_CURRENT_SOURCE_DIR}"
        "-I${PROJECT_SOURCE_DIR}/firmware/platforms/tp1"
        "-I${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}"
        "-I${PROJECT_SOURCE_DIR}/firmware/nuttx/boards/common"
        "-I${PROJECT_SOURCE_DIR}/firmware/nuttx/apps"
        ${doomgeneric_paths}
        ${doomgeneric_compile_options}
        -DARTY_DEMO1=1
    )
    foreach(define IN LISTS doomgeneric_defines)
        list(APPEND options "-D${define}")
    endforeach()
    if("lcd" IN_LIST instances)
        list(APPEND options -DARTY_LCD=1)
        if("ethernet" IN_LIST instances)
            list(
                APPEND options
                -DARTY_STREAM=1
                "-I${PROJECT_SOURCE_DIR}/src/doom-stream"
                "-I${CMAKE_CURRENT_SOURCE_DIR}/../arty-game-boot"
            )
        endif()
    endif()
    set(platform
        console_platform.c
        console_buttons.c
        console_display.c
        console_game.c
        console_input.c
    )
    if("ethernet" IN_LIST instances)
        list(APPEND platform console_remote.c)
    endif()
    compile_nuttx_game("${output}")
    set(inputs ${objects} ${ARCHIVES} "${rd32i_builtins_archive}")
    list(APPEND LINK_OPTIONS "--defsym=doom_framebuffer=${graphics}")
    doom_cpu_link_rom("${target}" "${output}" "${SCRIPT}" INPUTS ${inputs} OPTIONS ${LINK_OPTIONS})
    nuttx_game_image("${target}" "${output}" "${provider}" system ${inputs})

    if("lcd" IN_LIST instances)
        # Retain the UART image unchanged. Only the cold boot image starts a game.
        if("ethernet" IN_LIST instances)
            set(flash_guest nuttx-doom-stream-boot)
            set(slot_target arty-stream-slot)
            if(DOOM_CPU_TBT_LAUNCHER)
                include("${CMAKE_CURRENT_FUNCTION_LIST_DIR}/TbtLauncher.cmake")
                add_tbt_launcher()
            endif()
        else()
            set(flash_guest nuttx-doom-boot)
            set(slot_target arty-flash-slot)
        endif()
        doom_cpu_compile_source(
            autostart
            "${PROJECT_SOURCE_DIR}/firmware/nuttx/apps/autostart.c"
            "${output}"
            O2
            OPTIONS "@${FLAGS}" "-I${output}"
            DEPENDS ${provider} "${FLAGS}" "${output}/soc.h"
        )
        doom_cpu_link_rom(
            "${flash_guest}"
            "${output}"
            "${SCRIPT}"
            INPUTS "${output}/autostart.o" ${inputs}
            OPTIONS ${LINK_OPTIONS} --wrap=readline_fd_ex
        )
        arty_boot_slot(
            ${slot_target}
            ${target}
            "${output}/${flash_guest}.bin"
            ${ARTY_GAME_IMAGE_SIZE}
        )
    endif()

    if(slot_target)
        get_target_property(slot ${slot_target} ARTY_FLASH_SLOT)
    endif()
    nuttx_game_tests("${target}")
endfunction()

add_nuttx_doom(nuttx-doom rd32imd-console game)
add_nuttx_doom(nuttx-doom-lcd rd32imd-console-lcd game)
add_nuttx_doom(nuttx-doom-stream rd32imd-console-stream stream)
