#pragma once

#include <stdbool.h>
#include <stdint.h>

// Templates use network-order halfwords. The DMA fills the UDP checksum,
// frame number and part at transmission. No software pixel processing.
static inline uint16_t scanout_fold(uint32_t sum)
{
    sum = (sum >> 16) + (sum & 65535);
    return (sum >> 16) + (sum & 65535);
}

static inline uint16_t mac_pair(const uint8_t *mac)
{
    return (uint16_t)mac[0] << 8 | mac[1];
}

static inline void scanout_headers(volatile uint32_t *config,
                                   const uint8_t dest[6], const uint8_t src[6],
                                   uint32_t local, uint32_t peer, uint16_t port,
                                   uint32_t session)
{
    for (unsigned palette = 0; palette < 2; ++palette)
    {
        uint16_t length = 8 + 14 + (palette ? 512 : 1280);
        uint16_t header[28] = {mac_pair(dest),
                               mac_pair(dest + 2),
                               mac_pair(dest + 4),
                               mac_pair(src),
                               mac_pair(src + 2),
                               mac_pair(src + 4),
                               0x0800,
                               0x4500,
                               20 + length,
                               0,
                               0x4000,
                               0x4011,
                               0,
                               local >> 16,
                               local,
                               peer >> 16,
                               peer,
                               port,
                               port,
                               length,
                               0,
                               0x4944,
                               0x5831,
                               session >> 16,
                               session,
                               0,
                               0,
                               0};
        uint32_t ip = 0;
        for (unsigned i = 7; i < 17; ++i)
            ip += header[i];
        header[12] = ~scanout_fold(ip);
        uint32_t udp = length + 17;
        for (unsigned i = 13; i < 25; ++i)
            udp += header[i];
        header[20] = scanout_fold(udp);
        for (unsigned i = 0; i < 28; ++i)
            *config = ((palette * 32 + i) << 16) | header[i];
    }
}
