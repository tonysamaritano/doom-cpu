"""Prepare Doom Tiny's WHX renderer for single-core RD32IM."""

from pathlib import Path
import re


def select_branch(source: str, condition: str, take_true: bool, count: int) -> str:
    """Resolve one upstream #if while preserving any nested directives."""
    directive = re.compile(r"^#\s*(if|ifdef|ifndef|elif|else|endif)\b.*$", re.M)
    start = f"#if {condition}"
    openings = re.compile(rf"^{re.escape(start)}$", re.M)
    matches = len(openings.findall(source))
    if matches != count:
        raise ValueError(
            f"pd_render.cpp: expected {count} occurrence(s) of {start!r}, found {matches}"
        )
    while (opening := openings.search(source)) is not None:
        depth = 0
        alternative = None
        for line in directive.finditer(source, opening.end()):
            if line[1] in ("if", "ifdef", "ifndef"):
                depth += 1
            elif line[1] == "endif":
                if depth == 0:
                    stop = alternative.start() if alternative else line.start()
                    branch = source[opening.end() + 1:stop] if take_true else (
                        source[alternative.end() + 1:line.start()] if alternative else ""
                    )
                    source = source[:opening.start()] + branch + source[line.end() + 1:]
                    break
                depth -= 1
            elif depth == 0:
                if line[1] != "else" or alternative:
                    raise ValueError(f"unexpected branch after {start}")
                alternative = line
        else:
            raise ValueError(f"missing #endif for {start}")
    return source


def prepare(root: Path) -> None:
    path = root / "src/pd_render.cpp"
    source = path.read_text(encoding="utf-8")

    def replace(before: str, after: str = "", count: int = 1) -> None:
        nonlocal source
        if source.count(before) != count:
            raise ValueError(f"{path.name}: expected {count} occurrence(s) of {before!r}")
        source = source.replace(before, after)

    def replace_section(begin: str, end: str, replacement: str = "") -> None:
        first = source.index(begin)
        last = source.index(end, first + len(begin))
        replace(source[first:last], replacement)

    replace(
        '#include "picodoom.h"\n#include "pico/sem.h"\n#include "hardware/gpio.h"\n#include "pico/divider.h"',
        '#include <stdint.h>\n#include <stdio.h>\n#include <stdlib.h>\n#include "picodoom.h"',
    )
    replace('#include "i_video.h"\n}', '#include "i_video.h"\n}\n#include "doom_platform.h"')
    replace("#include <set>\n")
    replace_section("// todo compare with and without\n", "pre_wipe_state_t pre_wipe_state;")
    replace("CU_REGISTER_DEBUG_PINS(flat_decode, patch_decode, full_render, render_thing, render_flat, start_end)\n")
    replace("extern uint8_t restart_song_state;\n")
    replace("void I_UpdateSound(void);\n")
    replace_section(
        "#include <algorithm>\n", "// seems to work\n",
        """template <typename T>
static T smaller(T a, T b) {
    return b < a ? b : a;
}

template <typename T>
static T larger(T a, T b) {
    return a < b ? b : a;
}

static uint32_t reciprocal_scale(fixed_t scale) {
    return scale ? UINT32_MAX / (uint32_t)scale : UINT32_MAX;
}

#define FastFixedMul FixedMul

""",
    )
    replace(
        'extern uint8_t __aligned(4) frame_buffer[2][SCREENWIDTH * MAIN_VIEWHEIGHT];\n',
    )
    replace(" // this is also used for patch decoding in core1 (since flats are done by then)")
    replace_section("static void SafeUpdateSound() {", "static bool column_is_psprite")
    replace("if (*vp == 255 && *p == plane_num)", "if (vp < vp_end && *vp == 255 && *p == plane_num)")
    replace("    sem_release(&core1_wake);\n")
    replace_section(
        "static void interp_init()", "    vpatchlists->framebuffer->header.max",
        """void pd_init() {
    static vpatchlists_t patch_lists;
    vpatchlists = &patch_lists;
""",
    )
    source = select_branch(source, "USE_CORE1_FOR_REGULAR", False, 3)
    replace_section(
        "#if USE_CORE1_FOR_FLATS\n    sem_init", "    memset(patch_hash_offsets",
    )
    replace(
        "hw_divider_u32_quotient_inlined(0xffffffff, pd_scale)",
        "reciprocal_scale(pd_scale)",
        count=4,
    )
    replace(
        """                                // NOTE: we assume we have no IRQs on this core using the divider
                                fixed_t scale = hw_divider_s32_quotient_inlined((SCREENWIDTH / 4), (index + 1));
                                //fixed_t scale = (SCREENWIDTH / 4) / (index + 1);
""",
        """                                fixed_t divisor = (fixed_t)(index + 1);
                                fixed_t scale = divisor ? (SCREENWIDTH / 4) / divisor : -1;
""",
    )
    replace_section("        if (!(col & 63) && get_core_num())", "        if (i != -1) {")
    replace(
        "    bool simple_path = get_core_num();",
        "    // Use the cached decoder path from core 0.",
    )
    replace("if (!simple_path && offset_or_inverse_slot >= 0)", "if (offset_or_inverse_slot >= 0)")
    replace_section(
        "        if (simple_path) {", "            while (patch_decoder_circular_buf_write_pos",
        "        {\n",
    )
    replace("        uint8_t *decoder_tmp = simple_path ? flat_decoder_tmp : patch_decoder_tmp;\n")
    replace("space_needed, decoder_tmp, effective_decoder_buf_size", "space_needed, patch_decoder_tmp, sizeof(patch_decoder_tmp)", count=3)
    replace_section(
        "        // todo make this correct for each core", "        int decoder_tmp_use_estimate;",
    )
    replace("        if (!simple_path) {\n", "        {\n")
    replace(
        "            default:\n                assert(false);\n        }\n        assert(pos - pdi.decoder",
        """            default:
                I_Error("Unsupported WHX patch encoding %u", (unsigned)header->encoding);
        }
        assert(pos - pdi.decoder""",
    )
    replace_section(
        "    if (get_core_num()) {\n        th_make_prefix_length_table",
        "        for (int i = 0; i < WHD_MAX_COL_UNIQUE_PATCHES;",
        "    {\n",
    )
    replace("__mul_instruction(c.yl, SCREENWIDTH)", "(c.yl * SCREENWIDTH)", count=5)
    replace(
        "    int16_t col_heads[w];",
        """    // The display list stores an eight-bit texture column index.
    int16_t col_heads[FROM_COL_HI_LO(7, 31) + 1];
    uint used_columns = smaller(w, (uint)count_of(col_heads));""",
    )
    replace("for(uint base = 0; base < w;) ", "for(uint base = 0; base < used_columns;) ")
    replace("        assert(limit <= w);\n", "        assert(limit <= w);\n        limit = smaller(limit, used_columns);\n")
    replace("                                    uint8_t prev_pixel;\n", "                                    uint8_t prev_pixel = 0;\n")
    replace_section(
        "// noinline as it uses alloca\n",
        "    for(int fd_num=0; fd_num < num_framedrawables; fd_num++) {\n        int i",
        """static void __noinline draw_regular_columns() {
    // Draw composite textures before masked patches, as the original core 0 does.
    for (int fd_num = 0; fd_num < num_framedrawables; ++fd_num) {
        int i = fd_heads[fd_num];
        if (i != -1 && framedrawables[fd_num].real_id > 0) {
            draw_composite_columns(framedrawables[fd_num].real_id, i);
        }
    }

    int16_t column_indices[WHD_PATCH_MAX_WIDTH];
    uint8_t column_heights[WHD_PATCH_MAX_WIDTH];
""",
    )
    replace("            uint32_t save = spin_lock_blocking(lock);\n")
    replace("            spin_unlock(lock, save);\n")
    replace("                DEBUG_PINS_SET(render_thing, 1<<core);\n")
    replace("                DEBUG_PINS_CLR(render_thing, 1<<core);\n")
    replace(
        "draw_patch_columns(-id, i, (int16_t*)buffer, buffer + WHD_PATCH_MAX_WIDTH * 2, translated)",
        "draw_patch_columns(-id, i, column_indices, column_heights, translated)",
    )
    replace_section("void pd_core1_loop() {", "void th_bit_overrun")
    replace(
        "    sem_acquire_blocking(&display_frame_freed);",
        "    doom_video_acquire_frame();",
    )
    replace("    sem_release(&render_frame_ready);", "    doom_video_submit_frame();")
    replace("    // ... now we can be parallel\n")
    replace("    draw_regular_columns(0);", "    draw_regular_columns();")
    replace("        // note we do this before core0_done so core1 is still playing music\n")
    replace("    sem_release(&core0_done);\n    sem_acquire_blocking(&core1_done);\n")
    replace("                    uint32_t base;\n")
    for condition, take_true, count in (
        ("!PICO_ON_DEVICE", False, 6),
        ("PICO_ON_DEVICE", False, 7),
        ("0 && PICO_ON_DEVICE", False, 1),
        ("0 && !PICO_ON_DEVICE", False, 3),
        ("!USE_CORE1_FOR_FLATS", True, 1),
        ("SHOW_COLUMN_STATS", False, 2),
        ("DUMP_SORTING", False, 4),
        ("USE_INTERP", False, 5),
        ("!USE_INTERP", True, 1),
        ("USE_XIPCPY", False, 2),
        ("!PICO_RP2350", True, 1),
        ("USE_PICO_NET", False, 1),
    ):
        source = select_branch(source, condition, take_true, count)
    # The headless benchmark hands the full indexed gameplay image to the host.
    replace(
        "    render_frame_buffer = frame_buffer[render_frame_index];\n\n"
        "    DEBUG_PINS_SET(full_render, 1);",
        """#ifdef DOOM_INDEXED_BENCH
    render_frame_buffer = doom_framebuffer;
#else
    render_frame_buffer = frame_buffer[render_frame_index];
#endif

    DEBUG_PINS_SET(full_render, 1);""",
    )
    replace("                    base = 0;\n")
    replace("base + screen_front", "screen_front")
    replace("base + (screen_front", "(screen_front")
    replace("std::min(", "smaller(", count=4)
    replace("std::max(", "larger(")
    source = re.sub(r"^[ \t]*#pragma GCC .*\n", "", source, flags=re.M)
    path.write_text(source, encoding="utf-8")
