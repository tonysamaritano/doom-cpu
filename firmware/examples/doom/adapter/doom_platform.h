/* SPDX-License-Identifier: GPL-2.0-or-later */
#ifndef DOOM_PLATFORM_H
#define DOOM_PLATFORM_H

#include <stdarg.h>
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C"
{
#endif

    enum
    {
        DOOM_VIDEO_WIDTH = 320,
        DOOM_VIDEO_HEIGHT = 200,
        DOOM_INDEXED_PLANE_HEIGHT = 168,
        DOOM_INDEXED_PLANE_BYTES = DOOM_VIDEO_WIDTH * DOOM_INDEXED_PLANE_HEIGHT,
        DOOM_INDEXED_PLANE_COUNT = 2,
    };

    typedef struct
    {
        int key;
        int character;
        bool pressed;
    } doom_key_event_t;

    typedef struct
    {
        void *context;
        void *zone;
        size_t zone_bytes;
        uint8_t (*planes)[DOOM_INDEXED_PLANE_BYTES];
        const uint8_t *whx;
        size_t whx_bytes;
        uint64_t (*time_us)(void *context);
        void (*sleep_ms)(void *context, unsigned milliseconds);
        bool (*poll_key)(void *context, doom_key_event_t *event);
        void (*service)(void *context);
        void (*stop)(void *context, int status, const char *format,
                     va_list args);
    } doom_platform_t;

    /* Bind once before entering the engine. Supply two adjacent indexed planes,
     * a zone in the short-pointer window, and an immutable, trusted WHX
     * mapping. Keep all three buffers word-aligned, disjoint and alive, and
     * supply a zone size that is a multiple of four bytes. Input and service
     * callbacks are optional. The stop callback must terminate or transfer
     * control out of the engine. */
    bool doom_platform_bind(const doom_platform_t *platform);

    /* After binding, initialize the shareware game and render the first E1M1
     * view. Call once per engine instance. */
    void doom_start_e1m1(void);
    void doom_start_demo(void);
    bool doom_step_demo(void);

    /* Read rows of the submitted frame in order, from 0 through 199. End the
     * presentation before advancing the engine again. Pixels are RGB565. */
    bool doom_video_begin(void);
    bool doom_video_row(unsigned y, uint16_t out[DOOM_VIDEO_WIDTH]);
    void doom_video_end(void);

    /* Engine video and platform internals. */
    extern uint8_t (*frame_buffer)[DOOM_INDEXED_PLANE_BYTES];
    const uint8_t *doom_platform_whx(size_t *size);
    void doom_platform_service(void);
    void doom_video_acquire_frame(void);
    void doom_video_submit_frame(void);

#ifdef DOOM_INDEXED_BENCH
    extern uint8_t doom_framebuffer[DOOM_VIDEO_HEIGHT * DOOM_VIDEO_WIDTH];
    void benchmark_frame_ready(void);
#endif

#ifdef __cplusplus
}
#endif

#endif
