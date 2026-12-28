#include "../peripheral_test.h"
#include "Vmii_mac.h"
#include "verilated_cov.h"
#include <cstdint>
#include <vector>

using Bytes = std::vector<uint8_t>;

static Bytes payload(unsigned length, unsigned bias = 0)
{
    Bytes data(length);
    for (unsigned i = 0; i < length; ++i)
        data[i] = length + 37 * i + bias;
    return data;
}

// Reference wire image, including the little-endian Ethernet FCS.
static Bytes nibbles(Bytes packet)
{
    uint32_t crc = UINT32_MAX;
    for (auto byte : packet)
    {
        crc ^= byte;
        for (unsigned i = 0; i < 8; ++i)
            crc = (crc >> 1) ^ ((crc & 1) ? 0xedb88320 : 0);
    }
    for (unsigned i = 0; i < 4; ++i)
        packet.push_back(~crc >> (8 * i));
    Bytes wire(15, 5);
    wire.push_back(13);
    for (auto byte : packet)
    {
        wire.push_back(byte & 15);
        wire.push_back(byte >> 4);
    }
    return wire;
}

struct Bench
{
    Vmii_mac &dut;
    bool aligned = false;
    Bytes packet(unsigned len) const
    {
        // Reusing a slot must not mask stale words from the earlier packet.
        return payload(len, aligned ? 0x55 : 0);
    }
    void edge(CData &clock)
    {
        if (aligned)
        {
            dut.clk = dut.rx_clk = dut.tx_clk = 0;
            dut.eval();
            dut.clk = dut.rx_clk = dut.tx_clk = 1;
            dut.eval();
            return;
        }
        clock = 0;
        dut.eval();
        clock = 1;
        dut.eval();
    }
    void idle()
    {
        for (int i = 0; i < 4; ++i)
        {
            tick(dut);
            edge(dut.rx_clk);
            edge(dut.tx_clk);
            check(!dut.tx_en, "TX enabled while idle");
        }
    }
    void reset(unsigned tx_clocks = 0)
    {
        dut.reset = 1;
        dut.req_valid = 1;
        tick(dut);
        check(!dut.req_ready && !dut.rsp_valid, "reset cancels requests");
        // The PHY can keep clocking throughout reset or resume after release.
        for (unsigned i = 0; i < tx_clocks; ++i)
        {
            edge(dut.tx_clk);
            check(!dut.tx_en, "TX enabled during reset");
        }
        dut.req_valid = dut.rx_dv = dut.rx_er = dut.reset = 0;
        idle();
        check(!dut.tx_en && !dut.rsp_valid, "idle after reset");
        check(access(0) == 0 && access(2) == 1, "empty queues");
    }

    uint32_t access(unsigned word, bool write = false, uint32_t data = 0,
                    bool fault = false, unsigned mask = 15)
    {
        dut.req_valid = 1;
        dut.req_word = word;
        dut.req_write = write;
        dut.req_data = data;
        dut.req_mask = mask;
        edge(dut.clk);
        check(dut.req_ready && dut.rsp_valid && dut.rsp_fault == fault,
              "MMIO response");
        dut.req_valid = 0;
        return dut.rsp_data;
    }

    void receive(const Bytes &frame, int error = -1, bool release = false)
    {
        dut.rx_dv = 1;
        for (int i = 0; i < int(frame.size()); ++i)
        {
            dut.rxd = frame[i];
            dut.rx_er = i == error;
            edge(dut.rx_clk);
            if (release && i == 32)
                access(0, true);
        }
        dut.rx_dv = dut.rx_er = 0;
        edge(dut.rx_clk);
        for (int i = 0; i < 3; ++i)
            tick(dut);
    }

    void read(unsigned len)
    {
        const auto data = packet(len);
        check(access(0) == len, "RX length without FCS");
        access(1, false, 0, true, 7);
        uint32_t word = 0;
        for (unsigned i = 0; i < len; ++i)
        {
            if (i % 4 == 0)
                word = access(1);
            check((word & 255) == data[i], "RX byte");
            word >>= 8;
        }
        access(1, false, 0, true);
        access(0, true);
    }

    void queue(unsigned len)
    {
        auto data = packet(len);
        data.resize((len + 3) & ~3u, 0xff);
        check(access(2) == 1, "TX space");
        for (unsigned i = 0; i < len; i += 4)
        {
            uint32_t word = 0;
            for (unsigned j = 0; j < 4; ++j)
                word |= uint32_t(data[i + j]) << (8 * j);
            access(3, true, word);
        }
        if (len == 1514)
            access(3, true, 0, true);
        access(2, true, len + 4, true);
        access(2, true, len);
    }

#ifdef CACHED_STREAM
    void dma(unsigned len)
    {
        check(dut.dma_space, "DMA slot available");
        auto data = packet(len);
        // Match scanout's random access. The header is filled last.
        for (unsigned i = len; i > 0; i -= 4)
        {
            dut.dma_address = i / 4 - 1;
            dut.dma_data = 0;
            for (unsigned j = 0; j < 4; ++j)
                dut.dma_data |= uint32_t(data[i - 4 + j]) << (8 * j);
            dut.dma_put = 1;
            edge(dut.clk);
        }
        dut.dma_put = 0;
        dut.dma_length = len;
        dut.dma_commit = 1;
        tick(dut);
        dut.dma_commit = 0;
    }
#endif

    void transmit(unsigned len, unsigned min_gap = 0)
    {
        auto data = packet(len);
        if (len < 60)
            data.resize(60);
        unsigned gap = 0;
        for (auto nibble : nibbles(data))
        {
            edge(dut.tx_clk);
            if (!gap)
            {
                while (!dut.tx_en && gap < 40)
                {
                    ++gap;
                    edge(dut.tx_clk);
                }
                check(gap >= min_gap, "TX gap");
            }
            check(dut.tx_en && dut.txd == nibble,
                  "TX preamble, data, padding or FCS");
        }
        edge(dut.tx_clk);
        check(!dut.tx_en, "TX ended");
        for (int i = 0; i < 3; ++i)
            tick(dut);
    }
};

int main(int argc, char **argv)
{
    check(argc == 2, "expected coverage path");
    VerilatedContext context;
    Vmii_mac dut(&context);
    Bench b{dut};
    b.reset(4);
    b.access(0, true, 1, true);
    b.access(1, true, 1, true);
    b.access(1, false, 0, true);
    b.access(3, false, 0, true);
    b.access(3, true, 1, true, 1);
    b.access(2, true, 13, true);
    b.access(2, true, 1515, true);

    auto frame = nibbles(payload(60));
    // A new run of 5s before the delimiter cannot repair a damaged preamble.
    auto damaged = frame;
    damaged[7] = 0;
    b.receive(damaged);
    check(!dut.rx_irq && b.access(0) == 0, "RX accepted a damaged preamble");
    b.receive(frame);
    b.read(60);

    b.receive(frame, 3);
    b.receive(frame, 15);
    b.receive(frame, 29);
    b.receive(nibbles(payload(59)));
    b.receive(nibbles(payload(1515)));
    frame[0] = 0;
    b.receive(frame);
    frame[0] = 5;
    frame[19] ^= 1;
    b.receive(frame);
    frame.pop_back();
    b.receive(frame);
    check(b.access(0) == 0, "RX rejects errors and malformed frames");

    // A dropped fifth frame must not overwrite any unread slot.
    for (unsigned i = 60; i <= 64; ++i)
        b.receive(nibbles(payload(i)));
    for (unsigned i = 60; i <= 63; ++i)
        b.read(i);
    check(!dut.rx_irq && b.access(0) == 0, "RX published a fifth frame");

    for (unsigned i = 60; i <= 63; ++i)
        b.receive(nibbles(payload(i)));
    b.receive(nibbles(payload(70)), -1, true);
    for (unsigned i = 61; i <= 63; ++i)
    {
        check(dut.rx_irq, "RX interrupt while descriptors remain");
        b.read(i);
        check(dut.rx_irq == (i != 63), "RX interrupt at release reply");
    }
    check(b.access(0) == 0, "full at SFD discards entire frame");
    b.receive(nibbles(payload(1514)));
    b.read(1514);
    b.queue(14);
    b.queue(1514);
    check(!b.access(2), "both TX slots owned by PHY");
    b.access(3, true, 0, true);
    b.transmit(14);
    b.queue(61);
    b.transmit(1514, 23);
    b.transmit(61, 23);
    b.queue(63);
    b.receive(nibbles(payload(63)));
    dut.rx_dv = 1;
    for (int i = 0; i < 70; ++i)
    {
        dut.rxd = frame[i];
        b.edge(dut.rx_clk);
        b.edge(dut.tx_clk);
    }
    check(dut.tx_en, "reset during TX");
    b.reset(4);
    b.queue(60);
    b.transmit(60);
    b.receive(nibbles(payload(60)));
    b.read(60);
#ifdef CACHED_STREAM
    b.reset();
    // The PHY clock is stopped while both independent queues fill.
    b.dma(1336);
    b.dma(568);
    b.queue(61);
    b.queue(62);
    check(!dut.dma_space && !b.access(2), "both producers backpressured");
    b.transmit(61);
    b.transmit(1336, 23);
    b.transmit(62, 23);
    b.transmit(568, 23);
    check(dut.dma_space && b.access(2), "both producers resumed");
    b.receive(nibbles(payload(64)));
    check(dut.rx_irq, "level interrupt while RX occupied");
    b.read(64);
    b.idle();
    check(!dut.rx_irq, "level interrupt cleared after drain");
    b.dma(1336);
    b.queue(65);
    for (int i = 0; i < 60; ++i)
        b.edge(dut.tx_clk);
    check(dut.tx_en, "reset while DMA and CPU own slots");
    b.reset();
    b.dma(568);
    b.transmit(568);
#endif
    // Coincident edges let the idle reader see a write to its slot.
    // No such read is usable until the descriptor crosses the FIFO.
    b.reset();
    b.aligned = true;
    b.queue(60);
    b.transmit(60);
    b.receive(nibbles(b.packet(60)));
    b.read(60);
#ifdef CACHED_STREAM
    b.dma(568);
    b.transmit(568);
#endif
    context.coveragep()->write(argv[1]);
}
