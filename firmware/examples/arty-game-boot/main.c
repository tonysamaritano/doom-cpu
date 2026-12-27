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

static uint32_t readback(uint32_t size)
{
    /* Re-read the complete image after all writes, so address aliasing
     * across blocks is observable. Mix little-endian words as in pixels.py. */
    uint32_t digest = 2166136261u;
    for (uint32_t i = 0; i < size / 4; ++i)
        digest = (digest ^ image[i]) * 16777619u;
    return digest;
}

#ifdef FLASH_BASE
static int boot_flash(void)
{
    /* SW3 is sampled before any flash transaction, including the header. */
    if (*(volatile uint32_t *)(uintptr_t)INPUTS_BASE & FLASH_RECOVERY)
        return 0;
    const volatile uint32_t *slot =
        (const volatile uint32_t *)(uintptr_t)(FLASH_BASE + FLASH_OFFSET);
    _Static_assert(FLASH_LIMIT <= GAME_SIZE &&
                       FLASH_OFFSET + 16 + FLASH_LIMIT <= FLASH_SIZE,
                   "the boot slot must fit in flash");
    if (slot[0] != FLASH_MAGIC)
        return 0;
    uint32_t size = slot[1];
    if (!size || (size & 3) || size > FLASH_LIMIT || slot[2] != ~size)
        return 0;
    uint32_t expected = slot[3];
    for (uint32_t i = 0; i < size / 4; ++i)
        image[i] = slot[4 + i];
    return readback(size) == expected;
}
#endif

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

    uint32_t digest = readback(size);
    send_byte('V');
    for (unsigned shift = 0; shift < 32; shift += 8)
        send_byte(digest >> shift);
    return digest == expected;
}

void main(void)
{
#ifdef FLASH_BASE
    if (boot_flash())
    {
        send_line("FLASH OK");
        ((void (*)(void))(uintptr_t)GAME_BASE)();
        return;
    }
    send_line("RECOVERY");
#endif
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
