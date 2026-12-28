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

#ifdef TBT_LAUNCHER
#include "supervisor.h"

// Backlog is one. A peer that timed out in the queue can leave a
// buffered hello on a closed socket. NuttX's unbuffered send then
// waits for an ACK forever. Discard pending connections at handoff
// and while another viewer is active. A fresh peer can retry.
static inline void console_reject_pending(int fd)
{
    int pending = accept4(fd, NULL, NULL, SOCK_NONBLOCK);
    if (pending >= 0)
        close(pending);
}

static inline int console_listener(void)
{
    int fd = session_listener();
    if (fd >= 0)
        console_reject_pending(fd);
    return fd;
}

static inline int console_listen(int fd)
{
    (void)fd;
    return 0;
}
#else
static inline void console_reject_pending(int fd)
{
    (void)fd;
}

static inline int console_listener(void)
{
    return console_endpoint(SOCK_STREAM, STREAM_SESSION);
}

static inline int console_listen(int fd)
{
    return listen(fd, 1);
}
#endif
