#pragma once
#include "rd32_devices.h"

bool devices_start(bool *bypass);
void devices_stop(void);
uint8_t *devices_pixels(void);
bool devices_counters(uint32_t counters[COUNTERS]);
bool devices_panel(struct rd32_panel *info);
bool devices_keys(struct rd32_keys *keys);
bool devices_power(struct rd32_power *power);
