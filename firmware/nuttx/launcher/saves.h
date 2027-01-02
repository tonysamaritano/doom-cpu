#pragma once
#include <stdbool.h>
#include <stdint.h>

// The game supplies an in-memory Doom archive. Only the supervisor
// translates game slots to files and changes mounts.
enum
{
    SAVE_SLOTS = 6,
    SAVE_TITLE = 24,
    SAVE_LIMIT = 0x2c000
};

int saves_list(char titles[][SAVE_TITLE]);
int saves_read(unsigned slot, uint8_t *data);
int saves_write(unsigned slot, uint8_t *data, unsigned size);
// Read after a successful load, before the next slot operation.
bool saves_recovered(void);
bool saves_resync(void);

void saves_reset(void);
void saves_service(void);
