/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "v_video.h"

_Static_assert(SCREENWIDTH == DOOM_VIDEO_WIDTH &&
                   SCREENHEIGHT == DOOM_VIDEO_HEIGHT &&
                   MAIN_VIEWHEIGHT == DOOM_INDEXED_PLANE_HEIGHT,
               "Doom plane geometry changed");

void doom_video_acquire_frame(void)
{
}

void doom_video_submit_frame(void)
{
    if (next_video_type != VIDEO_TYPE_DOUBLE)
        I_Error("Indexed benchmark expected a gameplay frame");
    I_VideoBuffer = doom_framebuffer;
    V_RestoreBuffer();
    V_DrawPatchList(vpatchlists->overlays[next_overlay_index]);
    benchmark_frame_ready();
}
