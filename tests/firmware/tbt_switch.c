// Only this test link can supply alternate reference bytes. Each game still
// resets its own data, renders through the real TP1 and returns through Home.
#include "game.h"
#include "session.h"
#include <stdio.h>
#include <string.h>

static unsigned pass, draws;

void __real_home_drawn(void);

void __wrap_home_drawn(void)
{
    __real_home_drawn();
    if (++draws == 8)
    {
        char *quit[] = {"doom", "quit"};
        if (doom_main(2, quit))
            session_fault();
    }
}

void __wrap_launcher_wait(bool bypass)
{
    if (bypass || session_image().bytes)
        session_fault();
    draws = 0;
    struct game_image image = builtin_image();
    if (++pass > 4)
    {
        puts("SWITCH DONE");
        session_fault();
    }
    if (pass == 1 || pass == 4)
    {
        session_open(image);
        if (!session_claim(REQUESTED))
            session_fault();
        return;
    }

    extern uint8_t __iwad_start[], __iwad_end[];
    // Shift the complete archive one byte so directory and lump accesses
    // must tolerate unaligned input. Keep another slot for a test reference.
    if (image.size * 2 + 1 > (uintptr_t)__iwad_end - (uintptr_t)__iwad_start)
        session_fault();
    uint8_t *window = __iwad_start + 1;
    if (pass == 3)
    {
        uint8_t *reference = window + image.size;
        memcpy(reference, image.bytes, image.size);
        // The pinned shareware release starts with PLAYPAL at byte 12.
        for (unsigned i = 12; i < 12 + 768; i++)
            reference[i] ^= 255;
        image.bytes = reference;
        session_open(image);
    }
    if (!session_claim(LIBRARY))
        session_fault();
    memcpy(window, image.bytes, image.size);
    image.bytes = window;
    if (!session_publish(image))
        session_fault();
}
