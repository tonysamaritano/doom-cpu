/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "console_remote.h"
#include "console_display.h"
#include "console_endpoint.h"
#include "console_peer.h"
#include "irq_timer.h"
#ifdef TBT_STORAGE
#include "keyboard.h"
#endif

#include <arpa/inet.h>
#include <errno.h>
#include <netinet/arp.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <unistd.h>

#ifdef TBT_LAUNCHER
#include <poll.h>
#include <sched.h>
#include <stdio.h>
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

// Exactly one task owns all sockets, even when a game exits abruptly.
static int listener = -1, controls, client = -1;
static struct console_peer input;
static uint32_t activity;
static unsigned received, sent;
static uint8_t hello[8];
static uint8_t peer_mac[6];
static struct sockaddr_in peer;

static void disconnect(void)
{
#ifdef TBT_STORAGE
    viewer_keyboard_release();
#endif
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
    int tcp = console_endpoint(SOCK_STREAM, STREAM_SESSION);
    if (tcp < 0)
        return false;
    int udp = console_endpoint(SOCK_DGRAM, STREAM_INPUT);
    if (udp < 0 || listen(tcp, 1) < 0)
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

#ifndef TBT_LAUNCHER
uint32_t remote_command(uint32_t now, int *yaw)
{
    *yaw = 0;
    if (listener < 0)
        return 0;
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

#else
// One packet per wakeup. Unlike the standalone game, a connected
// launcher keeps draining input even when no game is sampling it.
static void read_control(uint32_t now)
{
    uint8_t packet[STREAM_INPUT_SIZE + 1];
    struct sockaddr_in from;
    socklen_t len = sizeof(from);
    ssize_t n = recvfrom(controls, packet, sizeof(packet), 0,
                         (struct sockaddr *)&from, &len);
    if (n >= 0 && from.sin_addr.s_addr == peer.sin_addr.s_addr &&
        peer_receive(&input, packet, n))
    {
        activity = now;
#ifdef TBT_STORAGE
        viewer_keyboard_report(input.receiver.state.held & ~input.blocked,
                               input.receiver.taps);
        input.receiver.taps = 0;
#endif
    }
}

// The service sleeps until a connection arrives. While attached, sample
// the queue in bounded batches and wake periodically to enforce the lease.
int remote_service(int argc, char **argv)
{
    (void)argc;
    (void)argv;
#ifdef TBT_STORAGE
    if (!viewer_keyboard_start())
    {
        puts("Viewer keyboard unavailable");
        return 1;
    }
#endif
    if (!remote_start())
    {
        puts("Remote play unavailable, continuing locally");
        return 1;
    }
    for (;;)
    {
        struct pollfd wait[] = {
            {.fd = listener, .events = POLLIN},
            {.fd = client, .events = POLLIN},
            {.fd = controls, .events = POLLIN},
        };
        int rc = poll(wait, client < 0 ? 1 : 3, client < 0 ? -1 : 100);
        if (rc < 0)
        {
            if (errno == EINTR)
                continue;
            usleep(100000);
            continue;
        }
        uint32_t now = timer_word(IRQ_TIMER_COUNT_LO);
        if (client >= 0 && (wait[0].revents & POLLIN))
        {
            // Backlog one. Discard an extra viewer while the first owns
            // the session, even on a static menu or during a long load.
            int pending = console_accept(listener, NULL, NULL);
            if (pending >= 0)
                close(pending);
        }
        if (client >= 0 &&
            (now - activity > 2 * IRQ_TIMER_HZ ||
             (wait[1].revents & (POLLERR | POLLHUP | POLLNVAL)) ||
             (sent == sizeof(hello) && (wait[1].revents & POLLIN))))
            disconnect();
        else if (sent != sizeof(hello))
            handshake(now);
        else if (wait[2].revents & POLLIN)
            read_control(now);
#ifdef TBT_STORAGE
        if (client >= 0 && now - activity > IRQ_TIMER_HZ / 5)
            viewer_keyboard_release();
#endif
        // Bound the higher priority task even when packets are queued.
        if (client >= 0)
            usleep(5000);
    }
}

// A flat, single-core guest shares only control state with the game.
// Never hold the scheduler lock across a socket or display operation.
uint32_t remote_command(uint32_t now, int *yaw)
{
    *yaw = 0;
    sched_lock();
    bool live =
        sent == sizeof(hello) && (int32_t)(now - activity) <= IRQ_TIMER_HZ / 5;
#ifdef TBT_STORAGE
    if (live)
        peer_sample(&input, yaw);
    uint32_t keys = keyboard_sample(live);
#else
    uint32_t keys = live ? peer_sample(&input, yaw) : 0;
#endif
    sched_unlock();
    return keys;
}

#ifdef TBT_STORAGE
// Retain only continuous controls during a level change. A key blocked
// at an earlier ownership transfer still needs its physical release.
void remote_rebase(uint32_t preserve)
{
    sched_lock();
    peer_rebase(&input, preserve);
    keyboard_baseline(preserve);
    sched_unlock();
}
#endif

void remote_resume(void)
{
#ifdef TBT_STORAGE
    remote_rebase(0);
#else
    sched_lock();
    peer_baseline(&input);
    sched_unlock();
#endif
}
#endif
