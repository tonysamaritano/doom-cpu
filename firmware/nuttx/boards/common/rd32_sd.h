#pragma once

// Call only with the volume unmounted. A new request probes from idle.
#include <stdbool.h>
#define RD32_CARD "/dev/sd0"
int rd32_card_probe(bool writable);
void rd32_card_detach(void);
