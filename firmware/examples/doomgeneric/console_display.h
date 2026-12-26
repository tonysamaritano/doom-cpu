/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once

#include <stdbool.h>
#include <stdint.h>

/* The status read orders all earlier writes through the graphics bridge. */
bool console_drain_tp1(const volatile uint32_t *status);
