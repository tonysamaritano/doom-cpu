#pragma once

#include <stdint.h>

/* One directly attached IPv4 peer. All multi-byte fields use network order. */
enum
{
    STREAM_PEER = 0x0a000002,
    STREAM_SESSION = 5026,
    STREAM_VIDEO = 5027,
    STREAM_INPUT = 5028,
    STREAM_WIDTH = 320,
    STREAM_HEIGHT = 200,
    STREAM_STRIPE = 4 * STREAM_WIDTH,
    STREAM_PALETTE = STREAM_WIDTH * STREAM_HEIGHT / STREAM_STRIPE,
    STREAM_HEADER = 14,
    STREAM_INPUT_SIZE = 24
};

enum stream_key
{
    STREAM_FIRE,
    STREAM_USE,
    STREAM_FORWARD,
    STREAM_PAUSE,
    STREAM_BACK,
    STREAM_LEFT,
    STREAM_RIGHT,
    STREAM_MENU,
    STREAM_MAP,
    STREAM_STRAFE_LEFT,
    STREAM_STRAFE_RIGHT,
    STREAM_RUN,
    STREAM_STRAFE,
    STREAM_ENTER,
    STREAM_BACKSPACE,
    STREAM_YES,
    STREAM_NO,
    STREAM_WEAPON1,
    STREAM_WEAPON2,
    STREAM_WEAPON3,
    STREAM_WEAPON4,
    STREAM_WEAPON5,
    STREAM_WEAPON6,
    STREAM_WEAPON7,
    STREAM_KEY_COUNT
};

static inline uint16_t stream_read16(const uint8_t *p)
{
    return (uint16_t)p[0] << 8 | p[1];
}

static inline uint32_t stream_read32(const uint8_t *p)
{
    return (uint32_t)stream_read16(p) << 16 | stream_read16(p + 2);
}

static inline void stream_write32(uint8_t *p, uint32_t value)
{
    p[0] = value >> 24;
    p[1] = value >> 16;
    p[2] = value >> 8;
    p[3] = value;
}

static inline int stream_newer(uint32_t next, uint32_t last)
{
    return next != last && next - last < UINT32_C(0x80000000);
}
