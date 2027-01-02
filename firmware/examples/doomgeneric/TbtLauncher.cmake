# Build the conventional and SD launchers against their own kernels.
function(add_tbt_launcher name)
    set(ui "${PROJECT_SOURCE_DIR}/firmware/nuttx/launcher")
    if(name STREQUAL "nuttx-library")
        set(provider nuttx-libraries-storage)
        list(REMOVE_ITEM options "@${FLAGS}")
        foreach(key IN ITEMS FLAGS ARCHIVES)
            get_target_property(${key} ${provider} NUTTX_${key})
        endforeach()
        list(PREPEND options "@${FLAGS}")
        list(APPEND options -DTBT_STORAGE=1)
        list(APPEND LINK_OPTIONS --wrap=g_fat_operations --wrap=nsh_builtin)
        set(storage_units
            catalog
            edition
            image_file
            storage
            saves
            keyboard
            volume
            transfer
        )
        file(MAKE_DIRECTORY "${prepared}/storage")
        list(APPEND platform console_archive.c)
        foreach(unit IN ITEMS g_game m_menu p_saveg)
            add_custom_command(
                OUTPUT "${prepared}/storage/${unit}.c"
                COMMAND
                    "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_SOURCE_DIR}/prepare_saves.py"
                    "${engine}/${unit}.c" "${prepared}/storage/${unit}.c"
                DEPENDS
                    "${engine}/${unit}.c"
                    "${CMAKE_CURRENT_SOURCE_DIR}/prepare_saves.py"
                    "${CMAKE_CURRENT_SOURCE_DIR}/benchmark_sources.py"
                VERBATIM
            )
        endforeach()
        list(
            TRANSFORM sources
            REPLACE "^.*/(g_game|m_menu|p_saveg)[.]c$" "${prepared}/storage/\\1.c"
        )
    endif()
    set(out "${PROJECT_BINARY_DIR}/targets/${name}")
    # The data-only slot is outside both boot records and all OS allocations.
    get_property(rom GLOBAL PROPERTY "DOOM_CPU_SOC.${PROFILE}.WINDOW.ROM0.BASE")
    get_property(code GLOBAL PROPERTY "DOOM_CPU_SOC.${PROFILE}.WINDOW.ROM0.SIZE")
    get_property(heap GLOBAL PROPERTY "DOOM_CPU_SOC.${PROFILE}.WINDOW.SRAM0.BASE")
    math(EXPR start "${rom} + ${code}")
    math(EXPR limit "${start} + 24 * 1024 * 1024")
    if(NOT heap OR limit GREATER heap)
        message(FATAL_ERROR "External IWAD would overlap the NuttX heap")
    endif()
    string(
        APPEND regions
        "
__iwad_start = ${start};
__iwad_end = ${limit};
ASSERT(__iwad_start >= ORIGIN(ROM) + LENGTH(ROM), \"IWAD overlaps ROM\")
ASSERT(__iwad_end <= ORIGIN(SRAM), \"IWAD overlaps SRAM\")
"
    )
    # Render work includes libc copies and clears. Keep them immediately after
    # the engine so launcher and kernel growth cannot change their cache sets.
    set(engine_sections "")
    if(storage_units)
        set(engine_sections .engine)
        string(
            APPEND regions
            "
SECTIONS {
    .engine : {
        KEEP(*(.text.start))
        *.deferred.o(EXCLUDE_FILE (*heretic.deferred.o) .text .text.*)
        *(.text.memcpy .text.memset .text.memmove)
    } > ROM
} INSERT BEFORE .text;
"
        )
    endif()
    file(CONFIGURE OUTPUT "${out}/memory.ld" CONTENT "@regions@" @ONLY)
    set(facts TBT_OS="${VERSION}" TBT_MHZ="${CACHED_CPU_MHZ}" TBT_BAUD="${CACHED_BAUD}")
    set(meter_dir "${PROJECT_BINARY_DIR}/targets/power-meter")
    set(art_dir "${out}/art")
    set(art "${art_dir}/phobos.inc")
    set(mark "${art_dir}/uac.inc")
    add_custom_command(
        OUTPUT "${art}"
        COMMAND "${CMAKE_COMMAND}" -E make_directory "${art_dir}"
        COMMAND "${Python3_EXECUTABLE}" -I -B "${ui}/pack_uac.py" "${doomgeneric_wad}" "${art}"
        DEPENDS "${ui}/pack_uac.py" "${ui}/pack_mark.py" doomgeneric-wad "${doomgeneric_wad}"
        VERBATIM
    )
    add_custom_command(
        OUTPUT "${mark}"
        COMMAND "${CMAKE_COMMAND}" -E make_directory "${art_dir}"
        COMMAND "${Python3_EXECUTABLE}" -I -B "${ui}/pack_mark.py" "${doomgeneric_wad}" "${mark}"
        DEPENDS "${ui}/pack_mark.py" doomgeneric-wad "${doomgeneric_wad}"
        VERBATIM
    )

    # Only engine code allocates from the private game heap.
    # The network service owns its sockets and state across game lifetimes.
    list(REMOVE_ITEM platform console_remote.c)
    list(APPEND platform console_home.c)
    compile_nuttx_game(
        "${out}"
        -DTBT_LAUNCHER=1
        "-I${ui}"
        -Dmalloc=game_malloc
        -Dcalloc=game_calloc
        -Drealloc=game_realloc
        -Dfree=game_free
        -Dstrdup=game_strdup
    )
    # Keep the hot renderer ahead of the menu. Adding a page or a storage
    # driver must not move the inner loops to different instruction cache sets.
    set(game_objects ${objects})
    set(inputs ${ARCHIVES} "${rd32i_builtins_archive}")
    set(objects "")
    list(TRANSFORM facts PREPEND "-D" OUTPUT_VARIABLE definitions)
    set(ui_options
        "@${FLAGS}"
        "-I${ui}"
        "-I${meter_dir}"
        "-I${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}"
        "-I${art_dir}"
        "-I${output}"
        "-I${ui}/../boards/common"
        "-I${ui}/../apps"
        "-I${CMAKE_CURRENT_SOURCE_DIR}"
        "-I${PROJECT_SOURCE_DIR}/src/doom-stream"
        "-I${PROJECT_SOURCE_DIR}/firmware/examples/arty-game-boot"
        -DTBT_LAUNCHER=1
        ${definitions}
    )
    if(storage_units)
        list(APPEND ui_options -DTBT_STORAGE=1)
    endif()
    foreach(
        unit
        IN
        ITEMS
            uac
            telemetry
            power
            meter
            rd32_devices
            devices
            monitor
            launcher
            foreground
            viewer
            console_remote
            session
            supervisor
            game_heap
            console_session
            ${storage_units}
    )
        set(source "${ui}/${unit}.c")
        if(unit STREQUAL "meter" OR unit STREQUAL "rd32_devices")
            set(source "${ui}/../boards/common/${unit}.c")
        elseif(unit STREQUAL "console_remote")
            set(source "${CMAKE_CURRENT_SOURCE_DIR}/console_remote.c")
        elseif(unit STREQUAL "console_session")
            set(source "${ui}/../apps/${unit}.c")
        endif()
        doom_cpu_compile_source(
            "${unit}"
            "${source}"
            "${out}"
            Os
            OPTIONS ${ui_options}
            DEPENDS ${provider} "${FLAGS}" "${output}/soc.h" ${art} ${mark}
        )
        list(APPEND objects "${out}/${unit}.o")
    endforeach()
    list(PREPEND objects ${game_objects})
    if(storage_units)
        include("${PROJECT_SOURCE_DIR}/firmware/examples/heretic/Heretic.cmake")
        heretic_program(heretic_object)
        list(APPEND objects "${heretic_object}")
    endif()
    # Only the supervisor can spawn a game on scratch. Shell commands
    # run on standard NuttX task stacks, even when invoked in background.
    list(REMOVE_ITEM LINK_OPTIONS --wrap=task_spawn)
    doom_cpu_link_rom(
        "${name}"
        "${out}"
        "${SCRIPT}"
        INPUTS ${objects} ${inputs}
        OPTIONS ${LINK_OPTIONS} --wrap=nsh_initialize
        SECTIONS ${engine_sections}
    )
    nuttx_game_image("${name}" "${out}" "${provider}" private ${objects} ${inputs})

    include("${CMAKE_CURRENT_FUNCTION_LIST_DIR}/TbtCold.cmake")
    if(BUILD_TESTING AND storage_units)
        include("${PROJECT_SOURCE_DIR}/tests/firmware/TbtStorage.cmake")
    elseif(BUILD_TESTING)
        include("${PROJECT_SOURCE_DIR}/tests/firmware/Tbt.cmake")
        add_tbt_tests(
            "${name}"
            "${out}"
            "${ui}"
            WAD "${doomgeneric_wad}"
            SCRIPT "${SCRIPT}"
            SLOT "${cold}/slot.bin"
            PREVIEW "${art}" "${ui}/uac.c"
            ART "${art_dir}"
            MARK "${mark}"
            METER "${meter_dir}"
            HOST_DEFINITIONS ${facts}
            GUEST_OPTIONS ${options}
            GUEST_DEPENDS ${provider} "${FLAGS}" "${output}/soc.h"
            LINK_INPUTS ${objects} ${inputs}
            LINK_OPTIONS ${LINK_OPTIONS} --wrap=nsh_initialize
        )
    endif()
endfunction()
