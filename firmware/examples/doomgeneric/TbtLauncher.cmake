# The optional image shares the console's kernel, game objects and memory map.
function(add_tbt_launcher)
    set(ui "${PROJECT_SOURCE_DIR}/firmware/nuttx/launcher")
    set(name nuttx-tbt)
    set(out "${PROJECT_BINARY_DIR}/targets/${name}")
    file(CONFIGURE OUTPUT "${out}/memory.ld" CONTENT "@regions@" @ONLY)
    set(facts TBT_OS="${VERSION}" TBT_MHZ="${CACHED_CPU_MHZ}" TBT_BAUD="${CACHED_BAUD}")
    set(flags "@${FLAGS}" "-I${ui}")
    set(instruments "")
    if(DOOM_CPU_TBT_UI STREQUAL "CLASSIC")
        include("${ui}/Lvgl.cmake")
        set(renderer menu)
        list(APPEND flags -isystem "${root}")
        list(APPEND facts LV_KCONFIG_IGNORE)
    else()
        set(instruments telemetry power meter monitor)
        set(meter_dir "${PROJECT_BINARY_DIR}/targets/power-meter")
        list(APPEND flags "-I${meter_dir}")
        list(APPEND options -DTBT_DASHBOARD=1)
        set(root "${out}/art")
        set(mark "${root}/uac.inc")
        list(APPEND flags "-I${root}")
        list(APPEND facts TBT_DASHBOARD=1 TBT_CLOCK_MHZ=${CACHED_CPU_MHZ})
        if(DOOM_CPU_TBT_UI STREQUAL "FOUNDRY")
            set(renderer foundry)
            set(art "${root}/foundry.inc")
            set(packer "${ui}/pack_art.py")
            set(source_art "${ui}/foundry.png")
        else()
            set(renderer uac)
            set(art "${root}/phobos.inc")
            set(packer "${ui}/pack_uac.py")
            set(source_art "${doomgeneric_wad}")
            list(APPEND facts TBT_UAC=1)
        endif()
        add_custom_command(
            OUTPUT "${art}"
            COMMAND "${CMAKE_COMMAND}" -E make_directory "${root}"
            COMMAND "${Python3_EXECUTABLE}" -I -B "${packer}" "${source_art}" "${art}"
            DEPENDS "${packer}" "${ui}/pack_mark.py" doomgeneric-wad "${source_art}"
            VERBATIM
        )
        add_custom_command(
            OUTPUT "${mark}"
            COMMAND "${CMAKE_COMMAND}" -E make_directory "${root}"
            COMMAND
                "${Python3_EXECUTABLE}" -I -B "${ui}/pack_mark.py" "${doomgeneric_wad}" "${mark}"
            DEPENDS "${ui}/pack_mark.py" doomgeneric-wad "${doomgeneric_wad}"
            VERBATIM
        )
    endif()
    # Only engine code allocates from the game heap. The OS, network stack
    # and optional LVGL renderer retain their normal libc allocator.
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
    set(inputs ${objects} ${ARCHIVES} "${rd32i_builtins_archive}")
    set(objects "")
    foreach(source IN LISTS lvgl_sources)
        cmake_path(GET source STEM unit)
        doom_cpu_compile_source(
            "${unit}"
            "${source}"
            "${out}"
            Os
            OPTIONS ${flags} -DLV_KCONFIG_IGNORE -Wno-unused-parameter
            DEPENDS ${provider} "${FLAGS}"
        )
        list(APPEND objects "${out}/${unit}.o")
    endforeach()
    list(TRANSFORM facts PREPEND "-D" OUTPUT_VARIABLE definitions)
    set(ui_options
        ${flags}
        "-I${output}"
        "-I${ui}/../boards/common"
        "-I${ui}/../apps"
        "-I${CMAKE_CURRENT_SOURCE_DIR}"
        "-I${PROJECT_SOURCE_DIR}/src/doom-stream"
        "-I${PROJECT_SOURCE_DIR}/firmware/examples/arty-game-boot"
        -DTBT_LAUNCHER=1
        ${definitions}
    )
    foreach(
        unit
        IN
        ITEMS
            ${renderer}
            ${instruments}
            launcher
            foreground
            session
            supervisor
            game_heap
            console_session
    )
        set(source "${ui}/${unit}.c")
        if(unit STREQUAL "console_session")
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
    # Only the supervisor can spawn a game on scratch. Shell commands
    # run on standard NuttX task stacks, even when invoked in background.
    list(REMOVE_ITEM LINK_OPTIONS --wrap=task_spawn)
    doom_cpu_link_rom(
        "${name}"
        "${out}"
        "${SCRIPT}"
        INPUTS ${objects} ${inputs}
        OPTIONS ${LINK_OPTIONS} --wrap=nsh_initialize
    )
    nuttx_game_image("${name}" "${out}" "${provider}" private ${objects} ${inputs})

    set(dashboard "")
    if(NOT DOOM_CPU_TBT_UI STREQUAL "CLASSIC")
        include("${CMAKE_CURRENT_FUNCTION_LIST_DIR}/TbtCold.cmake")
        set(dashboard
            SLOT
            "${cold}/slot.bin"
            MARK
            "${mark}"
            METER
            "${meter_dir}"
        )
    endif()

    if(BUILD_TESTING)
        include("${PROJECT_SOURCE_DIR}/tests/firmware/Tbt.cmake")
        add_tbt_tests(
            "${name}"
            "${out}"
            "${ui}"
            WAD "${doomgeneric_wad}"
            SCRIPT "${SCRIPT}"
            PREVIEW ${lvgl_sources} ${art} "${ui}/${renderer}.c"
            ART "${root}"
            HOST_DEFINITIONS ${facts}
            GUEST_OPTIONS ${options}
            GUEST_DEPENDS ${provider} "${FLAGS}" "${output}/soc.h"
            LINK_INPUTS ${objects} ${inputs}
            LINK_OPTIONS ${LINK_OPTIONS} --wrap=nsh_initialize ${dashboard}
        )
    endif()
endfunction()
