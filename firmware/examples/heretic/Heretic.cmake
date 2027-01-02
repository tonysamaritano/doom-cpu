# Each application has its own engine globals. Partially link just the
# Heretic objects, then hide all definitions except the task entry point.
function(heretic_program result)
    set(port "${CMAKE_CURRENT_FUNCTION_LIST_DIR}")
    set(work "${out}/heretic")
    set(tag chocolate-doom-3.1.0)
    set(src "${work}/chocolate-doom-${tag}/src")
    set(units
        am_map
        d_main
        f_finale
        g_game
        in_lude
        info
        m_random
        mn_menu
        p_ceilng
        p_doors
        p_enemy
        p_floor
        p_inter
        p_lights
        p_map
        p_maputl
        p_mobj
        p_plats
        p_pspr
        p_saveg
        p_setup
        p_sight
        p_spec
        p_switch
        p_telept
        p_tick
        p_user
        r_bsp
        r_data
        r_draw
        r_main
        r_plane
        r_segs
        r_things
        sb_bar
        sounds
    )
    list(TRANSFORM units PREPEND "heretic/")
    list(
        APPEND units
        m_fixed
        m_bbox
        d_event
        m_controls
        m_cheat
        z_zone
        v_video
        tables
        w_wad
        d_mode
        m_misc
    )
    list(TRANSFORM units PREPEND "${src}/")
    list(TRANSFORM units APPEND ".c")
    add_custom_command(
        OUTPUT "${work}/prepared"
        BYPRODUCTS ${units}
        COMMAND
            "${CMAKE_COMMAND}" "-DCACHE_DIR=${DOOM_CPU_DOWNLOAD_DIR}" "-DWORK=${work}"
            "-DTAG=${tag}" -P "${port}/Inputs.cmake"
        COMMAND "${CMAKE_COMMAND}" -E touch "${work}/prepared"
        DEPENDS
            "${port}/Inputs.cmake"
            "${port}/console.patch"
            "${PROJECT_SOURCE_DIR}/cmake/Download.cmake"
        VERBATIM
    )
    set(flags
        "@${FLAGS}"
        ${doomgeneric_paths}
        "-I${port}"
        "-I${src}"
        "-I${src}/heretic"
        "-I${src}/../textscreen"
        "-I${ui}"
        "-I${ui}/../boards/common"
        "-I${CMAKE_CURRENT_SOURCE_DIR}"
        "-I${PROJECT_SOURCE_DIR}/firmware/platforms/tp1"
        "-I${DOOM_CPU_TEXEL_PIPELINE_V1_REG_DIR}"
        "-I${output}"
        "-I${PROJECT_SOURCE_DIR}/src/doom-stream"
        -DTBT_LAUNCHER=1
        -DTBT_STORAGE=1
        -DARTY_STREAM=1
        -Dmalloc=game_malloc
        -Dcalloc=game_calloc
        -Drealloc=game_realloc
        -Dfree=game_free
        -Dstrdup=game_strdup
        -fwrapv
        -std=gnu11
    )
    set(heretic_test_flags ${flags} PARENT_SCOPE)
    set(parts "")
    foreach(source IN LISTS units)
        cmake_path(GET source STEM unit)
        set(extra -Wno-everything)
        set(opt O2)
        # Keep menu and intermission branches within RD32I's conditional jump range.
        if(unit MATCHES "^(in_lude|mn_menu)$")
            set(opt Os)
            list(APPEND extra -fno-inline-functions)
        elseif(unit STREQUAL "g_game")
            list(APPEND extra -fno-inline-functions)
        endif()
        doom_cpu_compile_source(
            "${unit}"
            "${source}"
            "${work}"
            ${opt}
            OPTIONS ${flags} ${extra}
            DEPENDS "${work}/prepared" ${provider} "${FLAGS}" "${output}/soc.h"
        )
        list(APPEND parts "${work}/${unit}.o")
    endforeach()
    foreach(
        unit
        IN
        ITEMS program platform graphics walls archive
    )
        doom_cpu_compile_source(
            "${unit}"
            "${port}/${unit}.c"
            "${work}"
            O2
            OPTIONS ${flags} -Wno-unused-parameter
            DEPENDS "${work}/prepared" ${provider} "${FLAGS}" "${output}/soc.h"
        )
        list(APPEND parts "${work}/${unit}.o")
    endforeach()
    set(bin "${DOOM_CPU_TOOLCHAIN_DIR}/llvm/bin")
    set(image "${out}/heretic.deferred.o")
    add_custom_command(
        OUTPUT "${image}"
        COMMAND
            "${bin}/lld" -flavor gnu -r --gc-sections -u heretic_run -o "${work}/game.rel" ${parts}
        COMMAND
            "${Python3_EXECUTABLE}" -I -B "${port}/isolate.py" "${bin}" "${work}/game.rel"
            "${image}"
        DEPENDS
            ${parts}
            "${bin}/lld"
            "${bin}/llvm-objcopy"
            "${bin}/llvm-objdump"
            "${port}/isolate.py"
        VERBATIM
    )
    set(${result} "${image}" PARENT_SCOPE)
endfunction()
