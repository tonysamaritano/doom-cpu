#include "viewer.h"
#include "console_display.h"
#include "console_remote.h"
#include "ethernet.h"
#include "protocol.h"
#include "rd32_display.h"
#include <nuttx/config.h>
#include <sched.h>
#include <stdio.h>
#include <string.h>

// The service owns the sockets and publishes a destination, never pixels.
// Only the foreground task touches the scanout registers.
struct destination
{
    uint8_t mac[6];
    uint32_t token;
};
static struct destination peer;
static volatile bool connected, pending;

void viewer_start(void)
{
    if (task_create("viewer", CONFIG_SYSTEM_NSH_PRIORITY + 1, 8192,
                    remote_service, NULL) < 0)
        puts("Cannot start viewer, continuing locally");
}

void stream_attach(const uint8_t mac[6], uint32_t token)
{
    sched_lock();
    memcpy(peer.mac, mac, sizeof(peer.mac));
    peer.token = token;
    pending = connected = true;
    sched_unlock();
}

void stream_detach(bool keep_panel)
{
    (void)keep_panel;
    connected = false;
}

bool viewer_connected(void)
{
    return connected;
}

bool viewer_mirror(void)
{
    if (!pending)
        return connected;

    sched_lock();
    struct destination current = peer;
    bool send = connected;
    pending = false;
    sched_unlock();
    if (send)
        rd32_panel_stream(current.mac, rd32_ethernet_address(),
                          CONFIG_NETINIT_IPADDR, STREAM_PEER, STREAM_VIDEO,
                          current.token);
    return send;
}
