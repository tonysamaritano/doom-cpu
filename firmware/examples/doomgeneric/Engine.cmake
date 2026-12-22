# DoomGeneric's SRC_DOOM, with the platform and file backend supplied here.
set(doomgeneric_sources
    dummy.c
    am_map.c
    doomdef.c
    doomstat.c
    dstrings.c
    d_event.c
    d_items.c
    d_iwad.c
    d_loop.c
    d_main.c
    d_mode.c
    d_net.c
    f_finale.c
    f_wipe.c
    g_game.c
    hu_lib.c
    hu_stuff.c
    info.c
    i_cdmus.c
    i_endoom.c
    i_joystick.c
    i_scale.c
    i_sound.c
    i_system.c
    i_timer.c
    memio.c
    m_argv.c
    m_bbox.c
    m_cheat.c
    m_config.c
    m_controls.c
    m_fixed.c
    m_menu.c
    m_misc.c
    m_random.c
    p_ceilng.c
    p_doors.c
    p_enemy.c
    p_floor.c
    p_inter.c
    p_lights.c
    p_map.c
    p_maputl.c
    p_mobj.c
    p_plats.c
    p_pspr.c
    p_saveg.c
    p_setup.c
    p_sight.c
    p_spec.c
    p_switch.c
    p_telept.c
    p_tick.c
    p_user.c
    r_bsp.c
    r_data.c
    r_draw.c
    r_main.c
    r_plane.c
    r_segs.c
    r_sky.c
    r_things.c
    sha1.c
    sounds.c
    statdump.c
    st_lib.c
    st_stuff.c
    s_sound.c
    tables.c
    v_video.c
    wi_stuff.c
    w_checksum.c
    w_file.c
    w_main.c
    w_wad.c
    z_zone.c
    i_input.c
    i_video.c
    doomgeneric.c
)
list(TRANSFORM doomgeneric_sources PREPEND "${engine}/")
find_package(Python3 REQUIRED COMPONENTS Interpreter)
set(prepared "${PROJECT_BINARY_DIR}/targets/doomgeneric-source")
file(MAKE_DIRECTORY "${prepared}")
foreach(name IN ITEMS d_main.c doomgeneric.c i_video.c m_misc.c)
    set(source "${engine}/${name}")
    set(patched "${prepared}/${name}")
    add_custom_command(
        OUTPUT "${patched}"
        COMMAND
            "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/prepare.py" "${source}"
            "${patched}"
        DEPENDS
            "${source}"
            "${CMAKE_CURRENT_LIST_DIR}/prepare.py"
            "${CMAKE_CURRENT_LIST_DIR}/benchmark_sources.py"
        VERBATIM
    )
    list(REMOVE_ITEM doomgeneric_sources "${source}")
    list(APPEND doomgeneric_sources "${patched}")
endforeach()
# Share the renderer loop preparation across the native reference and guests.
find_program(DOOM_CPU_PATCH patch REQUIRED)
function(doomgeneric_patch_source source patch output)
    add_custom_command(
        OUTPUT "${output}"
        COMMAND
            "${DOOM_CPU_PATCH}" -f -F 0 -r "${output}.rej" -o "${output}.tmp" -i "${patch}"
            "${source}"
        COMMAND "${CMAKE_COMMAND}" -E rename "${output}.tmp" "${output}"
        DEPENDS "${source}" "${patch}"
        VERBATIM
    )
endfunction()

set(renderer_source "${engine}/r_draw.c")
set(renderer_output "${prepared}/r_draw.c")
set(patches "${CMAKE_CURRENT_LIST_DIR}/patches")
doomgeneric_patch_source(
    "${renderer_source}"
    "${patches}/renderer-loop-inputs.patch"
    "${renderer_output}"
)
list(REMOVE_ITEM doomgeneric_sources "${renderer_source}")
list(APPEND doomgeneric_sources "${renderer_output}" "${CMAKE_CURRENT_LIST_DIR}/wad_memory.c")
set(doomgeneric_guest_sources "${CMAKE_CURRENT_LIST_DIR}/libc_port.c")

set(d_prepared "${prepared}/rd32imd")
file(MAKE_DIRECTORY "${d_prepared}")
doomgeneric_patch_source(
    "${engine}/m_fixed.c"
    "${patches}/tier1-fixed.patch"
    "${d_prepared}/m_fixed.c"
)
doomgeneric_patch_source(
    "${renderer_output}"
    "${patches}/tier1-renderer.patch"
    "${d_prepared}/r_draw.c"
)
set(doomgeneric_d_sources ${doomgeneric_sources})
list(TRANSFORM doomgeneric_d_sources REPLACE "^.*/(m_fixed|r_draw)[.]c$" "${d_prepared}/\\1.c")

# Apply the hardware renderer only to the tp0 image. Stage the patched inputs
# outside the pinned engine and share the Tier 1 fixed-point implementation.
set(tp_prepared "${prepared}/rd32imd-tp")
set(tp_staging "${tp_prepared}/patch-input")
set(tp_patch "${patches}/texel-pipeline.patch")
set(tp_inputs
    "${engine}/r_data.c"
    "${d_prepared}/r_draw.c"
    "${engine}/r_main.c"
    "${engine}/z_zone.c"
)
set(doomgeneric_tp_sources ${doomgeneric_d_sources})
set(tp_outputs "")
set(tp_staged_sources "")
foreach(input IN LISTS tp_inputs)
    cmake_path(GET input FILENAME name)
    list(REMOVE_ITEM doomgeneric_tp_sources "${input}")
    list(APPEND tp_outputs "${tp_prepared}/${name}")
    list(APPEND tp_staged_sources "${tp_staging}/${name}")
endforeach()
add_custom_command(
    OUTPUT ${tp_outputs}
    COMMAND "${CMAKE_COMMAND}" -E make_directory "${tp_staging}"
    COMMAND "${CMAKE_COMMAND}" -E copy ${tp_inputs} "${tp_staging}"
    COMMAND "${DOOM_CPU_PATCH}" -d "${tp_staging}" -f -F 0 -p1 -i "${tp_patch}"
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different ${tp_staged_sources} "${tp_prepared}"
    DEPENDS ${tp_inputs} "${tp_patch}"
    VERBATIM
)
list(APPEND doomgeneric_tp_sources ${tp_outputs})

# Keep the TP0 renderer's raw column and span hooks in TP1, and add its
# setup, directory, and asynchronous lifetime handling in a separate patch.
set(tp1_prepared "${prepared}/rd32imd-tp1")
set(tp1_staging "${tp1_prepared}/patch-input")
set(tp1_patch "${patches}/texel-pipeline-v1.patch")
set(tp1_inputs ${tp_outputs} "${engine}/r_plane.c" "${engine}/r_segs.c")
set(doomgeneric_tp1_sources ${doomgeneric_tp_sources})
set(tp1_outputs "")
set(tp1_staged_sources "")
foreach(input IN LISTS tp1_inputs)
    cmake_path(GET input FILENAME name)
    list(REMOVE_ITEM doomgeneric_tp1_sources "${input}")
    list(APPEND tp1_outputs "${tp1_prepared}/${name}")
    list(APPEND tp1_staged_sources "${tp1_staging}/${name}")
endforeach()
add_custom_command(
    OUTPUT ${tp1_outputs}
    COMMAND "${CMAKE_COMMAND}" -E make_directory "${tp1_staging}"
    COMMAND "${CMAKE_COMMAND}" -E copy ${tp1_inputs} "${tp1_staging}"
    COMMAND "${DOOM_CPU_PATCH}" -d "${tp1_staging}" -f -F 0 -p1 -i "${tp1_patch}"
    COMMAND "${CMAKE_COMMAND}" -E copy_if_different ${tp1_staged_sources} "${tp1_prepared}"
    DEPENDS ${tp1_inputs} "${tp1_patch}"
    VERBATIM
)
list(APPEND doomgeneric_tp1_sources ${tp1_outputs} "${CMAKE_CURRENT_LIST_DIR}/doom_tp1.c")

set(doomgeneric_defines CMAP256 DOOMGENERIC_RESX=320 DOOMGENERIC_RESY=200 NDEBUG)
set(doomgeneric_compile_options -fwrapv -fno-strict-aliasing)
# Upstream uses compatibility hooks, partial initializers, and signed indices.
set(doomgeneric_guest_warnings
    -Wno-unused-parameter
    -Wno-unused-but-set-parameter
    -Wno-unused-but-set-variable
    -Wno-unused-but-set-global
    -Wno-unused-const-variable
    -Wno-unused-variable
    -Wno-unused-function
    -Wno-missing-field-initializers
    -Wno-sign-compare
    -Wno-unterminated-string-initialization
)
