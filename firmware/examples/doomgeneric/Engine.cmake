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
function(doomgeneric_prepare source patched)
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
endfunction()

foreach(name IN ITEMS d_main.c doomgeneric.c i_video.c m_misc.c)
    set(source "${engine}/${name}")
    set(patched "${prepared}/${name}")
    doomgeneric_prepare("${source}" "${patched}")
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

# Patch staged copies so each renderer can build on the previous one without
# changing the pinned engine or any other image's sources.
function(doomgeneric_patch_renderer result directory patch)
    set(staging "${directory}/patch-input")
    set(outputs "")
    set(staged "")
    foreach(input IN LISTS ARGN)
        cmake_path(GET input FILENAME name)
        list(APPEND outputs "${directory}/${name}")
        list(APPEND staged "${staging}/${name}")
    endforeach()
    add_custom_command(
        OUTPUT ${outputs}
        COMMAND "${CMAKE_COMMAND}" -E make_directory "${staging}"
        COMMAND "${CMAKE_COMMAND}" -E copy ${ARGN} "${staging}"
        COMMAND "${DOOM_CPU_PATCH}" -d "${staging}" -f -F 0 -p1 -i "${patch}"
        COMMAND "${CMAKE_COMMAND}" -E copy_if_different ${staged} "${directory}"
        DEPENDS ${ARGN} "${patch}"
        VERBATIM
    )
    set(${result} ${outputs} PARENT_SCOPE)
endfunction()

# TP0 adds raw column and span hooks to the Tier 1 implementation.
set(tp_inputs
    "${engine}/r_data.c"
    "${d_prepared}/r_draw.c"
    "${engine}/r_main.c"
    "${engine}/z_zone.c"
)
doomgeneric_patch_renderer(
    tp_outputs
    "${prepared}/rd32imd-tp"
    "${patches}/texel-pipeline.patch"
    ${tp_inputs}
)
set(doomgeneric_tp_sources ${doomgeneric_d_sources})
list(REMOVE_ITEM doomgeneric_tp_sources ${tp_inputs})
list(APPEND doomgeneric_tp_sources ${tp_outputs})

# TP1 adds wall and plane setup, directories and asynchronous lifetimes.
set(tp1_prepared "${prepared}/rd32imd-tp1")
set(tp1_inputs ${tp_outputs} "${engine}/r_plane.c" "${engine}/r_segs.c")
doomgeneric_patch_renderer(
    tp1_outputs
    "${tp1_prepared}"
    "${patches}/texel-pipeline-v1.patch"
    ${tp1_inputs}
)
set(doomgeneric_tp1_sources ${doomgeneric_tp_sources})
list(REMOVE_ITEM doomgeneric_tp1_sources ${tp1_inputs})
list(APPEND doomgeneric_tp1_sources ${tp1_outputs} "${CMAKE_CURRENT_LIST_DIR}/doom_tp1.c")

# Arty runs the engine in DDR. Only the graphics aperture is visible to TP1.
# This is the final renderer for E1M1. Its r_data.c path appears in the
# guest image. DEMO1 patches this source again in its own directory.
set(e1m1_prepared "${prepared}/arty-e1m1")
set(arty_game_inputs
    "${tp1_prepared}/r_data.c"
    "${tp1_prepared}/r_draw.c"
    "${tp1_prepared}/r_plane.c"
    "${tp1_prepared}/r_segs.c"
)
doomgeneric_patch_renderer(
    arty_game_outputs
    "${e1m1_prepared}"
    "${patches}/arty-game.patch"
    ${arty_game_inputs}
)
set(doomgeneric_arty_game_sources ${doomgeneric_tp1_sources})
list(
    REMOVE_ITEM doomgeneric_arty_game_sources
    ${arty_game_inputs}
    "${CMAKE_CURRENT_LIST_DIR}/doom_tp1.c"
)
list(
    APPEND doomgeneric_arty_game_sources
    ${arty_game_outputs}
    "${CMAKE_CURRENT_LIST_DIR}/arty_tp1.c"
)

# Keep the 40-frame benchmarks and E1M1 on their original source sets.
# Full DEMO1 reaches sprite and composite edges beyond that prefix.
set(demo1_dir "${prepared}/arty-demo1")
file(MAKE_DIRECTORY "${demo1_dir}/tp1")
doomgeneric_patch_source(
    "${engine}/r_things.c"
    "${patches}/demo1-sprites.patch"
    "${demo1_dir}/r_things.c"
)
doomgeneric_patch_source(
    "${engine}/r_data.c"
    "${patches}/demo1-composite.patch"
    "${demo1_dir}/r_data.c"
)
# The native reference redraws every status bar number on every frame. The
# guests skip numbers that have not changed.
doomgeneric_patch_source(
    "${engine}/st_lib.c"
    "${patches}/demo1-status-bar.patch"
    "${demo1_dir}/st_lib.c"
)
# Keep the software guest's IWAD fast path out of the native reference.
doomgeneric_patch_renderer(
    demo1_cpu_sources
    "${demo1_dir}/cpu"
    "${patches}/demo1-cpu-columns.patch"
    "${demo1_dir}/r_data.c"
    "${engine}/r_plane.c"
    "${demo1_dir}/r_things.c"
)
file(MAKE_DIRECTORY "${demo1_dir}/tp1/composite")
doomgeneric_patch_source(
    "${e1m1_prepared}/r_data.c"
    "${patches}/demo1-composite.patch"
    "${demo1_dir}/tp1/composite/r_data.c"
)
doomgeneric_patch_renderer(
    demo1_fuzz_sources
    "${demo1_dir}/tp1"
    "${patches}/demo1-fuzz.patch"
    "${demo1_dir}/tp1/composite/r_data.c"
    "${e1m1_prepared}/r_draw.c"
)
doomgeneric_patch_source(
    "${e1m1_prepared}/r_plane.c"
    "${patches}/demo1-planes.patch"
    "${demo1_dir}/tp1/r_plane.c"
)
doomgeneric_patch_source(
    "${e1m1_prepared}/r_segs.c"
    "${patches}/demo1-short-walls.patch"
    "${demo1_dir}/tp1/r_segs.c"
)

# Live play and the full replay share the same TP1 renderer. Keep the
# object order stable for the pinned bare-metal guests.
set(demo1_tp1_sources ${doomgeneric_arty_game_sources})
list(TRANSFORM demo1_tp1_sources REPLACE "^.*/r_draw[.]c$" "${demo1_dir}/tp1/r_draw.c")
list(TRANSFORM demo1_tp1_sources REPLACE "^.*/st_lib[.]c$" "${demo1_dir}/st_lib.c")
list(
    REMOVE_ITEM demo1_tp1_sources
    "${engine}/r_things.c"
    "${e1m1_prepared}/r_data.c"
    "${e1m1_prepared}/r_plane.c"
    "${e1m1_prepared}/r_segs.c"
)
list(
    APPEND demo1_tp1_sources
    "${demo1_dir}/r_things.c"
    "${demo1_dir}/tp1/r_data.c"
    "${demo1_dir}/tp1/r_plane.c"
    "${demo1_dir}/tp1/r_segs.c"
)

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
