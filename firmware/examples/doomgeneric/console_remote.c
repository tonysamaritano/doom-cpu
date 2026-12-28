/* SPDX-License-Identifier: GPL-2.0-or-later */
#include "console_remote.h"
#include "console_display.h"
#include "input.h"
#include "irq_timer.h"

#include <arpa/inet.h>
#include <errno.h>
#include <netinet/arp.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <unistd.h>

/* The game task owns these sockets. Task teardown closes all three,
 * including on an engine error. No network callbacks touch game state. */
static int listener = -1, controls, client = -1;
static struct stream_receiver input;
static uint32_t activity;
static unsigned received, sent;
static uint8_t hello[8];
static uint8_t peer_mac[6];
static struct sockaddr_in peer;

static int endpoint(int type, int port)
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

static void disconnect(void)
{
    stream_detach(true);
    close(client);
    client = -1;
    received = sent = 0;
    input = (struct stream_receiver){0};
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
    input.session = stream_read32(hello + 4);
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
        client =
            accept4(listener, (struct sockaddr *)&peer, &len, SOCK_NONBLOCK);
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
        stream_attach(peer_mac, input.session);
}

bool remote_start(void)
{
    // Publish the listener only when both channels are ready.
    int tcp = endpoint(SOCK_STREAM, STREAM_SESSION);
    if (tcp < 0)
        return false;
    int udp = endpoint(SOCK_DGRAM, STREAM_INPUT);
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
            stream_receive(&input, packet, n))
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
    return stream_sample(&input, yaw);
}
