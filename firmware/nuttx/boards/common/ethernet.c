// Only schedule work on the interrupt stack. One LP worker owns the
// packet copy and TX quota. UART-only network builds retain polling.
#include <errno.h>
#include <nuttx/arch.h>
#include <nuttx/config.h>
#include <nuttx/irq.h>
#include <nuttx/net/netdev_lowerhalf.h>
#include <nuttx/wqueue.h>
#include <rd32_soc.h>
#include <string.h>

#include "ethernet.h"

static struct netdev_lowerhalf_s device;
static struct work_s poll_work;
static netpkt_t *pending;
static uint32_t packet[(CONFIG_NET_ETH_PKTSIZE + 3) / 4];
static volatile uint32_t *const regs = (volatile uint32_t *)ETHERNET_BASE;

_Static_assert(CONFIG_NET_ETH_PKTSIZE == 1514,
               "Ethernet II without VLAN or FCS");
_Static_assert(CONFIG_SCHED_LPNTHREADS == 1, "Serialize packet transfers");

#ifdef IRQ_ETHERNET_RX_LINE
static bool running;
static int rx_interrupt(int irq, void *context, void *arg)
{
    // Level stays asserted until the worker drains the descriptor FIFO.
    up_disable_irq(irq);
    netdev_lower_rxready(arg);
    return 0;
}
#endif

static void poll_mac(void *arg)
{
    struct netdev_lowerhalf_s *dev = arg;
    if (pending && regs[ETHERNET_TX_SPACE / 4])
    {
        netpkt_free(dev, pending, NETPKT_TX);
        pending = NULL;
        netdev_lower_txdone(dev);
    }
#ifdef IRQ_ETHERNET_RX_LINE
    if (pending && running)
        work_queue(LPWORK, &poll_work, poll_mac, arg, 1);
#else
    if (regs[ETHERNET_RX_LENGTH / 4])
        netdev_lower_rxready(dev);
    work_queue(LPWORK, &poll_work, poll_mac, arg, 1);
#endif
}

static int start(struct netdev_lowerhalf_s *dev)
{
    // The direct cable uses PHY strap autonegotiation. No MDIO link monitor.
    netdev_lower_carrier_on(dev);
#ifdef IRQ_ETHERNET_RX_LINE
    running = true;
    up_enable_irq(IRQ_ETHERNET_RX_LINE);
    return 0;
#else
    return work_queue(LPWORK, &poll_work, poll_mac, dev, 1);
#endif
}

static int stop(struct netdev_lowerhalf_s *dev)
{
#ifdef IRQ_ETHERNET_RX_LINE
    running = false;
    up_disable_irq(IRQ_ETHERNET_RX_LINE);
#endif
    work_cancel_sync(LPWORK, &poll_work);
    if (pending)
    {
        netpkt_free(dev, pending, NETPKT_TX);
        pending = NULL;
    }
    netdev_lower_carrier_off(dev);
    return 0;
}

static int transmit(struct netdev_lowerhalf_s *dev, netpkt_t *pkt)
{
    unsigned len = netpkt_getdatalen(dev, pkt);
    if (len < 14 || len > CONFIG_NET_ETH_PKTSIZE)
        return -EMSGSIZE;
    if (pending || !regs[ETHERNET_TX_SPACE / 4])
        return -EBUSY;
    if (netpkt_copyout(dev, (uint8_t *)packet, pkt, len, 0) != (int)len)
        return -EIO;
    for (unsigned i = 0; i < (len + 3) / 4; ++i)
        regs[ETHERNET_TX_DATA / 4] = packet[i];
    regs[ETHERNET_TX_SPACE / 4] = len;
    // Withhold our one quota token while both hardware slots are in use.
    if (regs[ETHERNET_TX_SPACE / 4])
        netpkt_free(dev, pkt, NETPKT_TX);
    else
    {
        pending = pkt;
#ifdef IRQ_ETHERNET_RX_LINE
        work_queue(LPWORK, &poll_work, poll_mac, dev, 1);
#endif
    }
    return 0;
}

static netpkt_t *receive(struct netdev_lowerhalf_s *dev)
{
    unsigned len = regs[ETHERNET_RX_LENGTH / 4];
    if (!len)
        goto drained;

    netpkt_t *pkt =
        len <= CONFIG_NET_ETH_PKTSIZE ? netpkt_alloc(dev, NETPKT_RX) : NULL;
    if (pkt)
    {
        for (unsigned i = 0; i < (len + 3) / 4; ++i)
            packet[i] = regs[ETHERNET_RX_DATA / 4];
        if (netpkt_copyin(dev, pkt, (uint8_t *)packet, len, 0) != (int)len)
        {
            netpkt_free(dev, pkt, NETPKT_RX);
            pkt = NULL;
        }
    }
    // Also release on allocation failure so the queue cannot wedge.
    regs[ETHERNET_RX_LENGTH / 4] = 1;
    if (pkt)
        return pkt;
drained:
#ifdef IRQ_ETHERNET_RX_LINE
    // A packet arriving between the empty read and re-enable reasserts
    // the level. Also rearm if allocation failed and the poll ends.
    if (running)
        up_enable_irq(IRQ_ETHERNET_RX_LINE);
#endif
    return NULL;
}

const uint8_t *rd32_ethernet_address(void)
{
    return (const uint8_t *)&device.netdev.d_mac.ether;
}

int rd32_ethernet_register(const uint8_t mac[6])
{
    static const struct netdev_ops_s ops = {
        .ifup = start,
        .ifdown = stop,
        .transmit = transmit,
        .receive = receive,
    };
    device.ops = &ops;
    device.quota[NETPKT_TX] = 1;
    device.quota[NETPKT_RX] = 1;
    device.rxtype = NETDEV_RX_WORK;
    device.priority = LPWORK;
    memcpy(&device.netdev.d_mac.ether, mac, 6);
#ifdef IRQ_ETHERNET_RX_LINE
    int result = irq_attach(IRQ_ETHERNET_RX_LINE, rx_interrupt, &device);
    if (result < 0)
        return result;
#endif
    return netdev_lower_register(&device, NET_LL_ETHERNET);
}
