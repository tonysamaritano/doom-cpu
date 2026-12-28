/* SPDX-License-Identifier: GPL-2.0-or-later */
/* Simulated pins select one failure at boot. Only intercept socket setup
 * inside remote_start. NSH and the network worker use the real calls. */
#include "soc.h"
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/socket.h>

int __real_rd32_ethernet_register(const uint8_t mac[6]);
bool __real_remote_start(void);
int __real_socket(int, int, int);
int __real_bind(int, const struct sockaddr *, socklen_t);
int __real_listen(int, int);
int __real_close(int);

static unsigned fault, step, opened;
static bool starting;

int __wrap_rd32_ethernet_register(const uint8_t mac[6])
{
    fault = *(const volatile uint32_t *)INPUTS_BASE;
    return fault ? __real_rd32_ethernet_register(mac) : -1;
}

static bool reject(void)
{
    return starting && ++step == fault;
}

int __wrap_socket(int family, int type, int protocol)
{
    int fd = reject() ? -1 : __real_socket(family, type, protocol);
    if (starting && fd >= 0)
        ++opened;
    return fd;
}

int __wrap_bind(int fd, const struct sockaddr *addr, socklen_t len)
{
    return reject() ? -1 : __real_bind(fd, addr, len);
}

int __wrap_listen(int fd, int backlog)
{
    return reject() ? -1 : __real_listen(fd, backlog);
}

int __wrap_close(int fd)
{
    int result = __real_close(fd);
    if (starting && !result)
        --opened;
    return result;
}

bool __wrap_remote_start(void)
{
    starting = true;
    bool ok = __real_remote_start();
    starting = false;
    printf("Probe %u calls %u sockets %u ready %d\n", fault, step, opened, ok);
    return ok;
}
