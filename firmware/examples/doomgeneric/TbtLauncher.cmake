# The optional image shares the console's kernel, game objects and memory map.
function(add_tbt_launcher)
    set(ui "${PROJECT_SOURCE_DIR}/firmware/nuttx/launcher")
    include("${ui}/Lvgl.cmake")
    set(name nuttx-tbt)
    set(out "${PROJECT_BINARY_DIR}/targets/${name}")
    file(CONFIGURE OUTPUT "${out}/memory.ld" CONTENT "@regions@" @ONLY)
    set(facts TBT_OS="${VERSION}" TBT_MHZ="${CACHED_CPU_MHZ}" TBT_BAUD="${CACHED_BAUD}")
    set(flags
        "@${FLAGS}"
        "-I${ui}"
        -DLV_KCONFIG_IGNORE
        -isystem
        "${root}"
    )
    # Only engine code allocates from the game heap. The OS, network stack
    # and LVGL retain their normal libc allocator.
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
            OPTIONS ${flags} -Wno-unused-parameter
            DEPENDS ${provider} "${FLAGS}"
        )
        list(APPEND objects "${out}/${unit}.o")
    endforeach()
    list(TRANSFORM facts PREPEND "-D" OUTPUT_VARIABLE definitions)
    foreach(
        unit
        IN
        ITEMS menu launcher foreground supervisor game_heap console_session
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
            OPTIONS
                ${flags}
                "-I${output}"
                "-I${ui}/../boards/common"
                "-I${ui}/../apps"
                "-I${CMAKE_CURRENT_SOURCE_DIR}"
                "-I${PROJECT_SOURCE_DIR}/src/doom-stream"
                "-I${PROJECT_SOURCE_DIR}/firmware/examples/arty-game-boot"
                -DTBT_LAUNCHER=1
                ${definitions}
            DEPENDS ${provider} "${FLAGS}" "${output}/soc.h"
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
    nuttx_game_image("${name}" "${out}" "${provider}" ${objects} ${inputs})

    if(BUILD_TESTING)
        include("${PROJECT_SOURCE_DIR}/tests/firmware/Tbt.cmake")
    endif()
endfunction()
