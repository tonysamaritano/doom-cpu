/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "console_remote.h"
#include "console_display.h"
#include "console_endpoint.h"
#include "console_peer.h"
#include "irq_timer.h"

#include <arpa/inet.h>
#include <errno.h>
#include <netinet/arp.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <unistd.h>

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

/* Task teardown closes the game descriptors, including on an engine error.
 * Only the launcher retains a separate reference to the TCP listener. */
static int listener = -1, controls, client = -1;
static struct console_peer input;
static uint32_t activity;
static unsigned received, sent;
static uint8_t hello[8];
static uint8_t peer_mac[6];
static struct sockaddr_in peer;

static void disconnect(void)
{
    stream_detach(true);
    close(client);
    client = -1;
    received = sent = 0;
    input = (struct console_peer){0};
}

static bool resolve_peer(void)
{
    // Resolve the Ethernet address of the TCP peer through NuttX's ARP
    // table. The client never supplies an arbitrary DMA destination.
    struct arpreq arp = {0};
    memcpy(&arp.arp_pa, &peer, sizeof(peer));
    if (memcmp(hello, "DCS1", 4) ||
        ioctl(client, SIOCGARP, (unsigned long)&arp) < 0)
        return false;
    input.receiver.session = stream_read32(hello + 4);
    memcpy(peer_mac, arp.arp_ha.sa_data, sizeof(peer_mac));
    memcpy(hello, "IDX1", 4);
    return true;
}

// A stream socket may split either eight-byte message at any byte.
static void handshake(uint32_t now)
{
    if (client < 0)
    {
        socklen_t len = sizeof(peer);
        client = console_accept(listener, (struct sockaddr *)&peer, &len);
        if (client < 0)
            return;
        if (peer.sin_addr.s_addr != htonl(STREAM_PEER))
        {
            disconnect();
            return;
        }
        activity = now;
    }
    if (received != sizeof(hello))
    {
        ssize_t n = recv(client, hello + received, sizeof(hello) - received, 0);
        if (n < 0 && errno == EAGAIN)
            return;
        if (n <= 0)
        {
            disconnect();
            return;
        }
        received += n;
        if (received < sizeof(hello))
            return;
        if (!resolve_peer())
        {
            disconnect();
            return;
        }
    }
    ssize_t n = send(client, hello + sent, sizeof(hello) - sent, 0);
    if (n < 0 && errno == EAGAIN)
        return;
    if (n <= 0)
    {
        disconnect();
        return;
    }
    sent += n;
    if (sent == sizeof(hello))
        stream_attach(peer_mac, input.receiver.session);
}

bool remote_start(void)
{
    // Publish the listener only when both channels are ready.
    int tcp = console_listener();
    if (tcp < 0)
        return false;
    int udp = console_endpoint(SOCK_DGRAM, STREAM_INPUT);
    if (udp < 0 || console_listen(tcp) < 0)
    {
        if (udp >= 0)
            close(udp);
        close(tcp);
        return false;
    }
    controls = udp;
    listener = tcp;
    return true;
}

uint32_t remote_command(uint32_t now, int *yaw)
{
    *yaw = 0;
    if (listener < 0)
        return 0;
    if (client >= 0)
        console_reject_pending(listener);
    if (client >= 0 && now - activity > 2 * IRQ_TIMER_HZ)
        disconnect();
    if (sent != sizeof(hello))
    {
        // Complete the nonblocking handshake alongside local play.
        handshake(now);
        return 0;
    }

    // Limit incoming work per tic. Stale or reordered datagrams never
    // renew the lease. A short outage releases actions before TCP expires.
    for (unsigned i = 0; i < 4; ++i)
    {
        uint8_t packet[STREAM_INPUT_SIZE + 1];
        struct sockaddr_in from;
        socklen_t len = sizeof(from);
        ssize_t n = recvfrom(controls, packet, sizeof(packet), 0,
                             (struct sockaddr *)&from, &len);
        if (n < 0)
            break;
        if (from.sin_addr.s_addr == peer.sin_addr.s_addr &&
            peer_receive(&input, packet, n))
            activity = now;
    }
    if (now - activity > IRQ_TIMER_HZ / 5)
    {
        uint8_t byte;
        ssize_t n = recv(client, &byte, 1, 0);
        if (n >= 0 || errno != EAGAIN)
            disconnect();
        return 0;
    }
    return peer_sample(&input, yaw);
}

void remote_pause(void)
{
    if (client >= 0)
        disconnect();
}

void remote_resume(void)
{
    // A viewer may have tried to rejoin while the child was parked.
    if (listener >= 0)
        console_reject_pending(listener);
}
