# DoomGeneric's SRC_DOOM, with the platform and file backend supplied here.
set(doomgeneric_sources
    dummy.c am_map.c doomdef.c doomstat.c dstrings.c d_event.c d_items.c d_iwad.c
    d_loop.c d_main.c d_mode.c d_net.c f_finale.c f_wipe.c g_game.c hu_lib.c hu_stuff.c
    info.c i_cdmus.c i_endoom.c i_joystick.c i_scale.c i_sound.c i_system.c i_timer.c
    memio.c m_argv.c m_bbox.c m_cheat.c m_config.c m_controls.c m_fixed.c m_menu.c
    m_misc.c m_random.c p_ceilng.c p_doors.c p_enemy.c p_floor.c p_inter.c p_lights.c
    p_map.c p_maputl.c p_mobj.c p_plats.c p_pspr.c p_saveg.c p_setup.c p_sight.c
    p_spec.c p_switch.c p_telept.c p_tick.c p_user.c r_bsp.c r_data.c r_draw.c r_main.c
    r_plane.c r_segs.c r_sky.c r_things.c sha1.c sounds.c statdump.c st_lib.c st_stuff.c
    s_sound.c tables.c v_video.c wi_stuff.c w_checksum.c w_file.c w_main.c w_wad.c
    z_zone.c i_input.c i_video.c doomgeneric.c)
list(TRANSFORM doomgeneric_sources PREPEND "${engine}/")
find_package(Python3 REQUIRED COMPONENTS Interpreter)
set(prepared "${PROJECT_BINARY_DIR}/targets/doomgeneric-source")
file(MAKE_DIRECTORY "${prepared}")
foreach(name IN ITEMS d_main.c doomgeneric.c i_video.c m_misc.c)
    set(source "${engine}/${name}")
    set(patched "${prepared}/${name}")
    add_custom_command(OUTPUT "${patched}"
        COMMAND "${Python3_EXECUTABLE}" -B "${CMAKE_CURRENT_LIST_DIR}/prepare.py"
            "${source}" "${patched}"
        DEPENDS "${source}" "${CMAKE_CURRENT_LIST_DIR}/prepare.py"
            "${CMAKE_CURRENT_LIST_DIR}/benchmark_sources.py"
        VERBATIM)
    list(REMOVE_ITEM doomgeneric_sources "${source}")
    list(APPEND doomgeneric_sources "${patched}")
endforeach()
# Compile the same patched renderer for the native reference and both guests.
find_program(DOOM_CPU_PATCH patch REQUIRED)
set(renderer_source "${engine}/r_draw.c")
set(renderer_patch "${CMAKE_CURRENT_LIST_DIR}/patches/renderer-loop-inputs.patch")
set(renderer_output "${prepared}/r_draw.c")
add_custom_command(OUTPUT "${renderer_output}"
    COMMAND "${DOOM_CPU_PATCH}" -f -F 0 -r "${renderer_output}.rej"
        -o "${renderer_output}.tmp" -i "${renderer_patch}" "${renderer_source}"
    COMMAND "${CMAKE_COMMAND}" -E rename "${renderer_output}.tmp" "${renderer_output}"
    DEPENDS "${renderer_source}" "${renderer_patch}"
    VERBATIM)
list(REMOVE_ITEM doomgeneric_sources "${renderer_source}")
list(APPEND doomgeneric_sources "${renderer_output}" "${CMAKE_CURRENT_LIST_DIR}/wad_memory.c")
set(doomgeneric_guest_sources "${CMAKE_CURRENT_LIST_DIR}/libc_port.c")

set(doomgeneric_defines CMAP256 DOOMGENERIC_RESX=320 DOOMGENERIC_RESY=200 NDEBUG)
set(doomgeneric_compile_options -fwrapv -fno-strict-aliasing)
# Upstream uses compatibility hooks, partial initializers, and signed indices.
set(doomgeneric_guest_warnings
    -Wno-unused-parameter -Wno-unused-but-set-parameter -Wno-unused-but-set-variable
    -Wno-unused-but-set-global -Wno-unused-const-variable -Wno-unused-variable
    -Wno-unused-function
    -Wno-missing-field-initializers -Wno-sign-compare -Wno-unterminated-string-initialization)
