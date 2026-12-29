#pragma once
#include "rd32_devices.h"
#include <nuttx/fs/ioctl.h>

// A full RGB888 palette write is staged until the panel-only PRESENT.
// Only the exclusive read/write open may submit or obtain the pixel address.
#define RD32_PANEL_PRESENT _LCDIOC(0x80)
