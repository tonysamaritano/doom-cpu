#pragma once

static const struct net_stats_s
{
    struct
    {
        unsigned recv, sent, drop, rexmit;
    } ipv4, tcp, udp;
} g_netstats = {{11, 12, 13, 0}, {21, 22, 23, 24}, {31, 32, 33, 0}};
