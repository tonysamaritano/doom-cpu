#pragma once
#include <stdint.h>
int rd32_ethernet_register(const uint8_t mac[6]);
const uint8_t *rd32_ethernet_address(void);
