/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once

#include <stdbool.h>
#include <stdint.h>

#ifdef TBT_LAUNCHER
int remote_service(int argc, char **argv);
#endif
bool remote_start(void);
uint32_t remote_command(uint32_t now, int *yaw);
void remote_resume(void);
#ifdef TBT_STORAGE
void remote_rebase(uint32_t preserve);
#endif
