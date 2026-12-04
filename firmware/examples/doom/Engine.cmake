# The Doom game and common engine for upstream's super-tiny WHX configuration.
# RD32I provides the platform services, and the engine reads the WAD from memory.
set(doom_engine_c_sources
    src/d_event.c src/d_iwad.c src/d_loop.c src/d_mode.c src/deh_str.c
    src/image_decoder.c src/m_argv.c src/m_bbox.c src/m_cheat.c src/m_config.c
    src/m_controls.c src/m_fixed.c src/m_misc.c src/net_client.c src/sha1.c src/tables.c
    src/tiny_huff.c src/v_diskicon.c src/v_video.c src/w_checksum.c src/w_file.c
    src/w_file_memory.c src/w_main.c src/w_merge.c src/w_wad.c src/z_zone.c
    src/pico/i_video.c

    src/doom/am_map.c src/doom/d_items.c src/doom/d_main.c src/doom/d_net.c
    src/doom/doomdef.c src/doom/doomstat.c src/doom/dstrings.c src/doom/f_finale.c
    src/doom/f_wipe.c src/doom/g_game.c src/doom/hu_lib.c src/doom/hu_stuff.c
    src/doom/info.c src/doom/m_menu.c src/doom/m_random.c src/doom/p_ceilng.c
    src/doom/p_doors.c src/doom/p_enemy.c src/doom/p_floor.c src/doom/p_inter.c
    src/doom/p_lights.c src/doom/p_map.c src/doom/p_maputl.c src/doom/p_mobj.c
    src/doom/p_plats.c src/doom/p_pspr.c src/doom/p_saveg.c src/doom/p_setup.c
    src/doom/p_sight.c src/doom/p_spec.c src/doom/p_switch.c src/doom/p_telept.c
    src/doom/p_tick.c src/doom/p_user.c src/doom/r_bsp.c src/doom/r_data.c
    src/doom/r_data_whd.c src/doom/r_draw.c src/doom/r_main.c src/doom/r_plane.c
    src/doom/r_segs.c src/doom/r_sky.c src/doom/r_things.c src/doom/sounds.c
    src/doom/statdump.c src/doom/st_lib.c src/doom/st_stuff.c src/doom/wi_stuff.c
)
set(doom_engine_adapter_include "${CMAKE_CURRENT_LIST_DIR}/adapter")
set(doom_engine_adapter_sources
    "${doom_engine_adapter_include}/platform.c"
    "${doom_engine_adapter_include}/sound_off.c"
)

set(doom_engine_options
    "-I${engine}/src" "-I${engine}/src/doom" "-I${engine}/src/pico"
    "-I${doom_engine_adapter_include}"
    -include "${CMAKE_CURRENT_LIST_DIR}/include/doom_port.h"
    -fno-builtin-printf -fno-builtin-snprintf

    # Upstream small_doom_common, add_doom_tiny, and tiny_settings features.
    -DDOOM_RD32I=1 -DDOOM_ONLY=1 -DDOOM_SMALL=1 -DDOOM_CONST=1 -DDOOM_TINY=1
    -DPICO_DOOM=1 -DSHRINK_MOBJ=1 -DUSE_SINGLE_IWAD=1 -DDEMO1_ONLY=1
    -DUSE_WHD=1 -DWHD_SUPER_TINY=1 -DUSE_MEMORY_WAD=1
    -DUSE_MEMMAP_ONLY=1 -DUSE_READONLY_MMAP=1 -DNO_FILE_ACCESS=1
    -DNO_USE_FLOAT=1 -DNO_USE_ARGS=1 -DNO_USE_EXIT=1 -DNO_USE_NET=1
    -DNO_USE_MOUSE=1 -DNO_USE_JOYSTICK=1 -DNO_USE_DEH=1 -DNO_USE_MUSIC_PACKS=1
    -DNO_USE_CHECKSUM=1 -DNO_USE_RELOAD=1 -DNO_USE_WIPE=1 -DNO_USE_FINALE_CAST=1 -DNO_USE_ENDDOOM=1
    -DNO_USE_FINALE_BUNNY=1 -DNO_USE_SAVE=1 -DNO_USE_LOAD=1 -DNO_USE_SAVE_CONFIG=1
    -DNO_USE_BOUND_CONFIG=1 -DNO_USE_LOADING_DISK=1 -DNO_SCREENSHOT=1
    -DNO_DEMO_RECORDING=1 -DPICO_NO_TIMING_DEMO=1 -DUSE_VANILLA_KEYBOARD_MAPPING_ONLY=1
    -DNO_USE_TIMIDITY=1 -DNO_USE_GUS=1 -DNO_USE_LIBSAMPLERATE=1 -DNO_USE_STATE_MISC=1
    -DUSE_RAW_MAPNODE=1 -DUSE_RAW_MAPVERTEX=1 -DUSE_RAW_MAPSEG=1 -DUSE_RAW_MAPLINEDEF=1
    -DUSE_RAW_MAPTHING=1 -DUSE_INDEX_LINEBUFFER=1 -DNO_Z_ZONE_ID=1 -DZ_MALOOC_EXTRA_DATA=1
    -DNO_Z_MALLOC_USER_PTR=1 -DUSE_THINKER_POOL=1 -DNO_INTERCEPTS_OVERRUN=1
    -DTEMP_IMMUTABLE_DISABLED=1 -DUSE_CONST_SFX=1 -DUSE_CONST_MUSIC=1

    # Upstream's Newhope renderer and compact game-side display lists.
    -DPICODOOM_RENDER_NEWHOPE=1 -DMERGE_DISTSCALE0_INTO_VIEWCOSSINANGLE=1
    -DUSE_FLAT_MAX_256=1 -DUSE_LIGHTMAP_INDEXES=1 -DNO_RDRAW=1 -DUSE_ERASE_FRAME=1
    -DNO_DRAW_MID=1 -DNO_DRAW_TOP=1 -DNO_DRAW_BOTTOM=1 -DNO_DRAW_MASKED=1 -DNO_DRAW_SKY=1
    -DNO_DRAW_SPRITES=1 -DNO_DRAW_PSPRITES=1 -DNO_VISPLANE_GUTS=1 -DNO_VISPLANE_CACHES=1
    -DNO_DRAWSEGS=1 -DNO_VISSPRITES=1 -DNO_MASKED_FLOOR_CLIP=1
    -DPD_DRAW_COLUMNS=1 -DPD_DRAW_MARKERS=1 -DPD_DRAW_PLANES=1 -DPD_SCALE_SORT=1
    -DPD_CLIP_WALLS=1 -DPD_QUANTIZE=1 -DPD_SANITY=1 -DPD_COLUMNS=1
    -DNO_USE_DS_COLORMAP=1 -DNO_USE_DC_COLORMAP=1 -DNO_USE_ZLIGHT=1
    -DFIXED_SCREENWIDTH=1 -DFLOOR_CEILING_CLIP_8BIT=1
)

set(doom_engine_vendor_options
    # The pinned sources have GCC-only pragmas, packed demo tags, and a table
    # of intentionally narrowed signed values in an unsigned representation.
    -Wno-unknown-pragmas -Wno-unknown-warning-option -Wno-unterminated-string-initialization
    -Wno-constant-conversion -Wno-tautological-constant-out-of-range-compare
    -Wno-unused-function -Wno-unused-parameter -Wno-unused-variable
    -Wno-unused-but-set-parameter -Wno-unused-but-set-variable
    -Wno-missing-field-initializers -Wno-sign-compare "-Wno-error=#warnings"
)
