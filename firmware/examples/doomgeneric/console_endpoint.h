/* SPDX-License-Identifier: GPL-2.0-or-later */
#pragma once

#include "protocol.h"
#include <arpa/inet.h>
#include <sys/socket.h>
#include <unistd.h>

static inline int console_endpoint(int type, int port)
{
    int fd = socket(AF_INET, type | SOCK_NONBLOCK, 0);
    const struct sockaddr_in local = {
        .sin_family = AF_INET,
        .sin_port = htons(port),
        .sin_addr.s_addr = htonl(CONFIG_NETINIT_IPADDR),
    };
    if (fd >= 0 && bind(fd, (const struct sockaddr *)&local, sizeof(local)) < 0)
    {
        close(fd);
        return -1;
    }
    return fd;
}
