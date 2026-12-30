#pragma once

// Call only with the volume unmounted. A new request probes from idle.
#include <stdbool.h>
#define RD32_CARD "/dev/sd0"
int rd32_card_probe(bool writable);
// Revoke write access even when an open reader prevents detaching.
void rd32_card_readonly(void);
// False if a sector transfer failed during this mount.
bool rd32_card_detach(void);
