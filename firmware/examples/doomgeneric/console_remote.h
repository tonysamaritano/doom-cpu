/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once

#include <stdbool.h>
#include <stdint.h>

bool remote_start(void);
uint32_t remote_command(uint32_t now, int *yaw);
void remote_pause(void);
void remote_resume(void);
