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
    foreach(unit IN ITEMS menu launcher autostart)
        set(source "${ui}/${unit}.c")
        if(unit STREQUAL "autostart")
            set(source "${ui}/../apps/autostart.c")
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
                "-I${PROJECT_SOURCE_DIR}/firmware/examples/arty-game-boot"
                -DTBT_LAUNCHER=1
                ${definitions}
            DEPENDS ${provider} "${FLAGS}" "${output}/soc.h"
        )
        list(APPEND objects "${out}/${unit}.o")
    endforeach()
    doom_cpu_link_rom(
        "${name}"
        "${out}"
        "${SCRIPT}"
        INPUTS ${objects} ${inputs}
        OPTIONS ${LINK_OPTIONS} --wrap=readline_fd_ex --wrap=nsh_initialize
    )
    nuttx_game_image("${name}" "${out}" "${provider}" ${objects} ${inputs})

    if(BUILD_TESTING)
        include("${PROJECT_SOURCE_DIR}/tests/firmware/Tbt.cmake")
    endif()
endfunction()
