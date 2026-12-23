/* One executable window, one entry point. DDR calibration and the
 * instruction-side handoff are owned by the board. */
#include "console.h"

enum
{
    BLOCK_BYTES = 4096,
};

static uint32_t block[BLOCK_BYTES / 4];
static volatile uint32_t *const image =
    (volatile uint32_t *)(uintptr_t)GAME_BASE;

static uint32_t receive_word(void)
{
    uint32_t word = 0;
    for (unsigned shift = 0; shift < 32; shift += 8)
        word |= (uint32_t)receive_byte() << shift;
    return word;
}

static int load_image(void)
{
    uint32_t size = receive_word();
    uint32_t expected = receive_word();
    if (!size || (size & 3) || size > GAME_SIZE)
    {
        send_byte('!');
        return 0;
    }
    send_byte('<');
    for (uint32_t offset = 0; offset < size; offset += BLOCK_BYTES)
    {
        /* The UART has a one-byte holding register. Keep all DDR stalls
         * between packets, while the sender is waiting for the ACK. */
        uint32_t count = size - offset;
        if (count > BLOCK_BYTES)
            count = BLOCK_BYTES;
        for (uint32_t i = 0; i < count / 4; ++i)
            block[i] = receive_word();
        for (uint32_t i = 0; i < count / 4; ++i)
            image[offset / 4 + i] = block[i];
        send_byte('.');
    }

    /* Re-read the complete image after all writes, so address aliasing
     * across blocks is observable. Mix little-endian words as in pixels.py. */
    uint32_t digest = 2166136261u;
    for (uint32_t i = 0; i < size / 4; ++i)
        digest = (digest ^ image[i]) * 16777619u;
    send_byte('V');
    for (unsigned shift = 0; shift < 32; shift += 8)
        send_byte(digest >> shift);
    return digest == expected;
}

void main(void)
{
    int verified = 0;
    for (;;)
    {
        uint8_t command = receive_byte();
        if (command == '?')
            send_line("BOOT");
        else if (command == 'L')
            verified = load_image();
        else if (command == 'G' && verified)
        {
            send_byte('+');
            ((void (*)(void))(uintptr_t)GAME_BASE)();
            return;
        }
        else
            send_byte('!');
    }
}
