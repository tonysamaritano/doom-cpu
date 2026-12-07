"""Adapt the pinned Tiny Doom platform sources in the build-local tree."""

from pathlib import Path


def replace(source: str, old: str, new: str, count: int = 1) -> str:
    matches = source.count(old)
    if matches != count:
        raise ValueError(
            f"Expected {count} Tiny Doom platform anchor(s) for {old[:80]!r}, found {matches}"
        )
    return source.replace(old, new)


def replace_region(source: str, start: str, end: str, replacement: str) -> str:
    first = source.index(start)
    last = source.index(end, first)
    return source[:first] + replacement + source[last:]


def prepare_video(path: Path) -> None:
    source = path.read_text()
    source = replace(source, '#include "pico.h"', '#include "doom_platform.h"')
    for header in (
        "pico/scanvideo.h", "pico/scanvideo/composable_scanline.h", "pico/multicore.h",
        "pico/sync.h", "pico/time.h", "hardware/gpio.h", "video_doom.pio.h",
        "hardware/dma.h", "hardware/structs/xip_ctrl.h",
    ):
        source = replace(source, f'#include "{header}"\n', "")
    source = replace(source, "#define SUPPORT_TEXT 1", "#define SUPPORT_TEXT 0")
    source = replace(source, "#define USE_INTERP PICO_ON_DEVICE", "#define USE_INTERP 0")
    source = replace(source, "CU_REGISTER_DEBUG_PINS(scanline_copy)\n", "")
    source = replace(source, "uint8_t __aligned(4) frame_buffer[2][SCREENWIDTH*MAIN_VIEWHEIGHT];\n", "")
    source = replace(source, '__scratch_x("shared_pal") ', "")
    source = replace(source, "semaphore_t render_frame_ready, display_frame_freed;\nsemaphore_t core1_launch;",
                     "static bool frame_pending;")
    source = replace(source, "uint32_t *saved_scanline_buffer_ptrs[PICO_SCANVIDEO_SCANLINE_BUFFER_COUNT];\n", "")
    source = replace_region(source, "#if USE_1280x1024x60\n", "#if USE_INTERP\nstatic interp_hw_save_t", "")
    source = replace(source, '__scratch_x("scanlines") scanline_func_double', "scanline_func_double")
    source = replace(source, "static uint16_t palette[256];", """static uint16_t rgb565(unsigned r, unsigned g, unsigned b)
{
    return (uint16_t)(((r >> 3) << 11) | ((g >> 2) << 5) | (b >> 3));
}

static uint16_t palette[256];""")
    source = replace(
        source, "palette[i] = PICO_SCANVIDEO_PIXEL_FROM_RGB8(r, g, b);",
        "palette[i] = rgb565(r, g, b);", count=2,
    )
    source = replace(source, "val |= (palette[*src++]) << 16;", "val |= (uint32_t)palette[*src++] << 16;")

    source = replace(source, "void __no_inline_not_in_flash_func(new_frame_stuff)()",
                     "static void new_frame_stuff(void)")
    source = replace(source, "if (sem_available(&render_frame_ready)) {\n        sem_acquire_blocking(&render_frame_ready);",
                     "if (frame_pending) {\n        frame_pending = false;")
    source = replace(source, "        sem_release(&display_frame_freed);\n", "")
    source = replace_region(source, 'void __scratch_x("scanlines") fill_scanlines()',
                            "// Bind all variables controlling video options", """#pragma GCC pop_options

void I_InitGraphics(void)
{
    stbar = resolve_vpatch_handle(VPATCH_STBAR);
    pd_init();
    initialized = true;
}

""")
    end = source.index("#if PICO_ON_DEVICE\nbool video_doom_adapt_for_mode")
    path.write_text(source[:end] + '''#ifdef DOOM_INDEXED_BENCH
#include "video_indexed.inc"
#else
#include "video_rows.inc"
#endif
#endif
''')


def prepare_wad(path: Path) -> None:
    source = path.read_text()
    source = replace_region(source, '#if PICO_BUILD\n#include "pico.h"',
                            "extern const wad_file_class_t memory_wad_file;", """#include "doom_platform.h"

const uint8_t *whd_map_base;

""")
    source = replace(source, "static const wad_file_t fileo", "static wad_file_t fileo")
    source = replace(source, '        .length = 0, // seemingly unused\n        .mapped = wad_map_base,\n        .path = "<here>",',
                     '        .path = "<mapped WHX>",')
    source = replace_region(source, "static wad_file_t *W_Memory_OpenFile", "static void W_Memory_CloseFile", """static wad_file_t *W_Memory_OpenFile(const char *path)
{
    (void)path;
    size_t length;
    whd_map_base = doom_platform_whx(&length);
    if (!whd_map_base)
        return NULL;
    fileo.mapped = whd_map_base;
    fileo.length = (unsigned int)length;
    return &fileo;
}

""")
    source = replace(source, "    memcpy(buffer, wad->mapped + offset, buffer_len);", """    if (offset >= wad->length)
        return 0;
    if (buffer_len > wad->length - offset)
        buffer_len = wad->length - offset;
    memcpy(buffer, wad->mapped + offset, buffer_len);""")
    path.write_text(source)


def prepare(root: Path) -> None:
    src = root / "src"
    prepare_video(src / "pico/i_video.c")
    prepare_wad(src / "w_file_memory.c")

    header = src / "i_system.h"
    header.write_text(replace(header.read_text(), """#if DOOM_TINY
#include "pico/sem.h"
extern semaphore_t render_frame_ready, display_frame_freed;
#endif
""", ""))
