/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Adapted from Tiny Commands' row presenter. The original Doom video code
 * supplies the indexed planes, palettes, wipe, and compressed overlays. */
_Static_assert(SCREENWIDTH == DOOM_VIDEO_WIDTH &&
                   SCREENHEIGHT == DOOM_VIDEO_HEIGHT &&
                   MAIN_VIEWHEIGHT == DOOM_INDEXED_PLANE_HEIGHT,
               "Doom plane geometry changed");

static bool presenting;
static unsigned next_row;

void doom_video_acquire_frame(void)
{
    if (presenting)
        I_Error("Doom cannot render while rows are being presented");
    if (frame_pending)
        new_frame_stuff();
}

void doom_video_submit_frame(void)
{
    frame_pending = true;
    doom_platform_service();
}

bool doom_video_begin(void)
{
    if (presenting || !frame_pending)
        return false;
    new_frame_stuff();
    next_row = 0;
    presenting = true;
    return true;
}

bool doom_video_row(unsigned y, uint16_t out[DOOM_VIDEO_WIDTH])
{
    if (!presenting || !out || y != next_row || y >= DOOM_VIDEO_HEIGHT)
        return false;
    union
    {
        uint16_t pixels[SCREENWIDTH];
        uint32_t words[SCREENWIDTH / 2];
    } row;
    memset(&row, 0, sizeof(row));
    if (display_video_type != VIDEO_TYPE_TEXT)
        scanline_funcs[display_video_type](row.words, (int)y);

    if (display_video_type >= FIRST_VIDEO_TYPE_WITH_OVERLAYS)
    {
        int previous = 0;
        for (int patch = vpatchlists->vpatch_starters[y]; patch;)
        {
            int next = vpatchlists->vpatch_next[patch];
            while (vpatchlists->vpatch_next[previous] &&
                   vpatchlists->vpatch_next[previous] < patch)
                previous = vpatchlists->vpatch_next[previous];
            vpatchlists->vpatch_next[patch] =
                vpatchlists->vpatch_next[previous];
            vpatchlists->vpatch_next[previous] = patch;
            previous = patch;
            patch = next;
        }

        vpatchlist_t *overlays = vpatchlists->overlays[display_overlay_index];
        previous = 0;
        for (int patch = vpatchlists->vpatch_next[0]; patch;
             patch = vpatchlists->vpatch_next[patch])
        {
            patch_t *data =
                resolve_vpatch_handle(overlays[patch].entry.patch_handle);
            if ((int)y - overlays[patch].entry.y < vpatch_height(data))
            {
                vpatchlists->vpatch_doff[patch] =
                    draw_vpatch(row.pixels, data, &overlays[patch],
                                vpatchlists->vpatch_doff[patch]);
                previous = patch;
            }
            else
                vpatchlists->vpatch_next[previous] =
                    vpatchlists->vpatch_next[patch];
        }
    }
    memcpy(out, row.pixels, sizeof(row.pixels));
    next_row++;
    return true;
}

void doom_video_end(void)
{
    presenting = false;
}
