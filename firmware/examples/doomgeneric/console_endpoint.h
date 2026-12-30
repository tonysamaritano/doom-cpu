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
#include <poll.h>
#endif

static inline int console_accept(int fd, struct sockaddr *addr, socklen_t *len)
{
#ifdef TBT_LAUNCHER
    // NuttX logs an empty nonblocking accept twice at error level. Both
    // admitting and rejecting viewers must first observe a queued peer.
    struct pollfd listener = {.fd = fd, .events = POLLIN};
    if (poll(&listener, 1, 0) != 1 || !(listener.revents & POLLIN))
        return -1;
#endif
    return accept4(fd, addr, len, SOCK_NONBLOCK);
}

#ifdef TBT_LAUNCHER

// Backlog is one. A peer that timed out in the queue can leave a
// buffered hello on a closed socket. NuttX's unbuffered send then
// waits for an ACK forever. Discard pending connections at handoff
// and while another viewer is active. A fresh peer can retry.
static inline void console_reject_pending(int fd)
{
    int pending = console_accept(fd, NULL, NULL);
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
