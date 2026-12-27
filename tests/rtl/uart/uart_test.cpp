#include "Vuart.h"
#include "uart_status.h"
#include "verilated_cov.h"
#include <algorithm>
#include <cstdint>
#include <cstdlib>
#include <iostream>
#include <vector>

namespace
{
constexpr int period = 16;
#ifdef TEST_RX_DEPTH
constexpr unsigned depth = TEST_RX_DEPTH;
#else
constexpr unsigned depth = 1;
#endif
#ifdef TEST_RX_TRIGGER
constexpr unsigned trigger = TEST_RX_TRIGGER;
#else
constexpr unsigned trigger = 1;
#endif
#ifdef TEST_TX_DEPTH
constexpr unsigned tx_depth = TEST_TX_DEPTH;
constexpr unsigned tx_trigger = TEST_TX_TRIGGER;
#else
constexpr unsigned tx_depth = 1;
constexpr unsigned tx_trigger = 0;
#endif
constexpr unsigned idle_bit = tx_depth > 1 ? UART_TX_IDLE : 0;
constexpr unsigned ready = idle_bit | UART_TX_READY;
constexpr int character = 10 * period;
void check(bool ok, const char *msg)
{
    if (!ok)
    {
        std::cerr << msg << '\n';
        std::exit(1);
    }
}
class Bench
{
    // Predict occupancy and frame boundaries from accepted writes alone.
    unsigned queued = 0;
    int shifting = 0;

  public:
    explicit Bench(VerilatedContext &ctx) : dut(&ctx)
    {
    }
    Vuart dut;
    std::vector<unsigned char> wire;
    void tick()
    {
        dut.clk = 0;
        dut.eval();
        const bool write = dut.req_write && !dut.req_word && (dut.req_mask & 1);
        const bool ready = !dut.reset && !(write && queued == tx_depth);
        check(dut.req_ready == ready, "TX backpressure");
        const bool accepted = ready && dut.req_valid;
        const bool status =
            accepted && !dut.req_write && dut.req_word && (dut.req_mask & 1);
        const bool idle = idle_bit && !queued && !shifting;
        if (dut.reset)
        {
            queued = 0;
            shifting = 0;
        }
        else
        {
            if (shifting)
                --shifting;
            else if (queued)
            {
                --queued;
                shifting = character;
            }
            if (accepted && write)
                ++queued;
        }
        dut.clk = 1;
        dut.eval();
        check(dut.tx_ready == (!dut.reset && queued < tx_depth), "TX space");
        check(dut.tx_irq == (!dut.reset && queued <= tx_trigger),
              "TX interrupt");
        if (status)
            check(dut.rsp_valid && bool(dut.rsp_data & UART_TX_IDLE) == idle,
                  "TX idle boundary");
        if (trigger == 1 || !dut.rx_available)
            check(dut.rx_irq == dut.rx_available, "incorrect RX interrupt");
        wire.push_back(dut.tx);
    }
    void idle(int n)
    {
        while (n-- > 0)
            tick();
    }
    void reset()
    {
        dut.req_valid = 0;
        dut.rx = 1;
        dut.reset = 1;
        tick();
        check(dut.tx && !dut.rsp_valid && !dut.req_ready && !dut.tx_ready &&
                  !dut.rx_available && !dut.rx_error,
              "reset");
        dut.reset = 0;
        tick();
        check(dut.tx_ready && !dut.rx_available && !dut.rx_error,
              "idle interrupt levels");
    }
    uint32_t bus(bool write, bool status, unsigned value = 0, unsigned mask = 1)
    {
        dut.req_valid = 1;
        dut.req_write = write;
        dut.req_word = status;
        dut.req_mask = mask;
        dut.req_data = value;
        dut.eval();
        unsigned wait = 0;
        while (!dut.req_ready)
        {
            check(++wait < 12 * period, "bus timeout");
            tick();
        }
        tick();
        check(dut.rsp_valid, "missing response");
        const uint32_t result = dut.rsp_data;
        dut.req_valid = 0;
        tick();
        check(!dut.rsp_valid, "duplicate response");
        return result;
    }
    void bit(bool b, int duration = period)
    {
        dut.rx = b;
        idle(duration);
    }
    void frame(unsigned byte, bool good = true, int duration = period)
    {
        bit(false, duration);
        for (unsigned i = 0; i < 8; i++)
            bit((byte >> i) & 1, duration);
        bit(good, duration);
    }
    void check_tx(const std::vector<unsigned> &bytes)
    {
        size_t pos = 0;
        for (auto value : bytes)
        {
            while (pos < wire.size() && wire[pos])
                ++pos;
            const unsigned bits = (1u << 9) | (value << 1);
            for (unsigned b = 0; b < 10; b++)
                for (int j = 0; j < period; j++)
                {
                    check(pos < wire.size() && wire[pos] == ((bits >> b) & 1),
                          "incorrect TX bit or duration");
                    ++pos;
                }
        }
        check(std::all_of(wire.begin() + pos, wire.end(),
                          [](auto b)
                          {
                              return b == 1;
                          }),
              "extra TX frame");
    }
};
} // namespace

int main(int argc, char **argv)
{
    if (argc != 2)
        return 2;
    VerilatedContext ctx;
    ctx.threads(1);
    Bench b(ctx);
    b.reset();
    check(b.bus(false, true) == ready && b.bus(false, false) == 0,
          "idle registers");
    b.bus(true, false, 0x11, 2); // ignored byte lane
    std::vector<unsigned> bytes;
    for (unsigned v = 0; v < 256; v++)
    {
        bytes.push_back(v);
        b.bus(true, false, v);
        if (v == tx_depth)
            check(!b.dut.tx_ready && b.bus(false, true) == 0,
                  "TX queue should be full");
    }
    b.idle((tx_depth + 1) * (character + 1) + period);
    check(b.dut.tx_ready, "TX ready after drain");
    b.check_tx(bytes);

    if (tx_depth > 1)
    {
        // A second write coincides with the transfer into the shifter.
        // Read STATUS every clock through the last stop bit, including
        // the handoff between frames and the cycle after the last write.
        for (unsigned count : {1u, 2u, tx_depth + 1})
        {
            bytes.clear();
            b.wire.clear();
            b.dut.req_valid = 1;
            b.dut.req_write = 1;
            b.dut.req_word = 0;
            b.dut.req_mask = 1;
            for (unsigned i = 0; i < count; ++i)
            {
                b.dut.req_data = 0x40 + i;
                bytes.push_back(b.dut.req_data);
                b.tick();
                check(b.dut.rsp_valid, "back-to-back write refused");
            }
            b.dut.req_write = 0;
            b.dut.req_word = 1;
            b.idle(count * (character + 1) + 2);
            check(b.dut.rsp_data == ready, "TX never drained");
            b.dut.req_valid = 0;
            b.tick();
            b.check_tx(bytes);
        }
    }

    for (unsigned v = 0; v < 256; v++)
    {
        b.frame(v);
        check(b.dut.rx_available &&
                  b.bus(false, true) == (ready | UART_RX_VALID),
              "RX valid");
        check(b.bus(false, false, 0, 2) == 0, "inactive read lane");
        check(b.bus(false, false) == v && !b.dut.rx_available &&
                  b.bus(false, true) == ready,
              "RX byte");
    }

    b.frame(0x59);
    b.dut.req_valid = 1;
    b.dut.req_write = 0;
    b.dut.req_word = 0;
    b.dut.req_mask = 1;
    b.dut.eval();
    check(b.dut.req_ready, "first stream read refused");
    b.tick();
    check(b.dut.rsp_valid && b.dut.rsp_data == 0x59 && b.dut.req_ready &&
              !b.dut.rx_available,
          "UART response prevented a new read");
    b.tick();
    check(b.dut.rsp_valid && b.dut.rsp_data == 0, "RX byte popped twice");
    b.dut.req_valid = 0;
    b.tick();
    check(!b.dut.rsp_valid, "extra UART response");

    b.wire.clear();
    b.bus(true, false, 0xa7);
    b.bus(true, false, 0x3c);
    for (unsigned i = 0; i < depth; ++i)
        b.frame(0x12 + i);
    b.frame(0x34);
    check(b.dut.rx_error &&
              b.bus(false, true) == (ready | UART_RX_VALID | UART_OVERRUN),
          "overrun level");
    for (unsigned i = 0; i < depth; ++i)
        check(b.bus(false, false) == ((0x12 + i) & 255),
              "overrun changed retained bytes");
    b.check_tx({0xa7, 0x3c});
    b.bus(true, true, UART_OVERRUN, 2);
    check(b.bus(false, true) == (ready | UART_OVERRUN), "masked clear");
    b.bus(true, true, UART_OVERRUN);
    check(!b.dut.rx_error && b.bus(false, true) == ready, "clear overrun");
    b.bit(false, 2);
    b.bit(true, period * 12);
    check(b.bus(false, true) == ready, "false start");
    b.frame(0x55, false);
    b.bit(false, period * 12);
    b.bit(true);
    check(b.dut.rx_error && b.bus(false, true) == (ready | UART_FRAMING),
          "bad stop bit or break");
    b.frame(0x81);
    check(b.bus(false, false) == 0x81, "framing recovery");
    b.bus(true, true, UART_FRAMING);
    check(b.bus(false, true) == ready, "clear framing");
    // Independent sender alternates 15 and 16 clocks to model baud skew.
    for (unsigned v : {0x55u, 0x82u})
    {
        unsigned bits = (1u << 9) | (v << 1);
        for (unsigned i = 0; i < 10; i++)
            b.bit((bits >> i) & 1, period - (i & 1));
        b.bit(true);
        check(b.bus(false, false) == v, "baud skew");
    }
    // Arrange a bus handshake on the edge that samples the stop bit.
    auto stop_sample = [&](unsigned value, bool stop)
    {
        b.bit(false);
        for (unsigned i = 0; i < 8; ++i)
            b.bit((value >> i) & 1);
        b.bit(stop, period / 2 + 2);
    };
    if (trigger > 1)
    {
        constexpr int timeout = 20 * period;
        stop_sample(0x31, true);
        b.tick();
        check(b.dut.rx_available && !b.dut.rx_irq &&
                  b.bus(false, true) == (ready | UART_RX_VALID),
              "batching changed raw status or interrupted too early");
        b.idle(timeout - 3);
        check(!b.dut.rx_irq, "short timeout");
        b.tick();
        check(b.dut.rx_irq && b.bus(false, false) == 0x31,
              "lone byte stranded");

        // Arrive one clock before each timeout, until the threshold wins.
        constexpr int sample = 9 * period + period / 2 + 3;
        for (unsigned i = 0; i < trigger; ++i)
        {
            if (i)
                b.idle(timeout - 1 - sample);
            stop_sample(i, true);
            check(!b.dut.rx_irq, "early interrupt during trickle");
            b.tick();
            check(b.dut.rx_irq == (i + 1 == trigger), "wrong RX threshold");
        }
        check(b.bus(false, false) == 0 && !b.dut.rx_irq, "partial drain");
        b.idle(timeout - 3);
        check(!b.dut.rx_irq, "early partial drain timeout");
        b.tick();
        check(b.dut.rx_irq, "partial drain stranded bytes");
        for (unsigned i = 1; i < trigger; ++i)
            check(b.dut.rx_irq && b.bus(false, false) == i, "late drain order");

        if (trigger < depth)
        {
            for (unsigned i = 0; i <= trigger; ++i)
                b.frame(i);
            check(b.dut.rx_irq, "RX interrupt lost above threshold");
            check(b.bus(false, false) == 0 && b.dut.rx_irq,
                  "RX interrupt lost on return to threshold");
            for (unsigned i = 1; i <= trigger; ++i)
                check(b.bus(false, false) == i, "above-threshold drain order");
        }
        b.frame(0x45);
        b.idle(period);
        b.reset();
        b.idle(timeout);
        check(!b.dut.rx_irq && !b.dut.rx_available, "timeout survived reset");
    }
    b.frame(0x69);
    stop_sample(0x96, true);
    check(b.bus(false, false) == 0x69, "coincident read returns old byte");
    check(b.bus(false, true) == (ready | UART_RX_VALID) &&
              b.bus(false, false) == 0x96,
          "coincident arrival retained");
    stop_sample(0x67, true);
    check(b.bus(false, false) == 0 && b.bus(false, false) == 0x67,
          "empty read consumed coincident arrival");
    // Cross the circular buffer boundary repeatedly at full and partial
    // occupancy. The pop on a stop sample must make room immediately.
    for (unsigned size : {depth, (depth + 1) / 2})
    {
        for (unsigned i = 0; i < size; ++i)
            b.frame(i);
        for (unsigned i = 0; i < 3 * depth; ++i)
        {
            stop_sample(i + size, true);
            check(b.bus(false, false) == (i & 255) && b.dut.rx_available &&
                      !b.dut.rx_error,
                  "coincident pop and push");
        }
        for (unsigned i = 0; i < size; ++i)
            check(b.bus(false, false) == ((3 * depth + i) & 255),
                  "RX tail order");
        check(!b.dut.rx_available, "queue did not drain");
    }
    for (unsigned i = 0; i < depth; ++i)
        b.frame(0x21 + i);
    stop_sample(0x33, true);
    b.bus(true, true, UART_OVERRUN);
    check(b.bus(false, true) == (ready | UART_RX_VALID | UART_OVERRUN),
          "overrun wins over simultaneous clear");
    for (unsigned i = 0; i < depth; ++i)
        check(b.bus(false, false) == ((0x21 + i) & 255),
              "overrun preserves byte");
    stop_sample(0, false);
    b.bus(true, true, UART_OVERRUN | UART_FRAMING);
    b.bit(true);
    check(b.bus(false, true) == (ready | UART_FRAMING),
          "new framing error wins over clear");
    b.bus(true, true, UART_FRAMING);
    for (unsigned i = 0; i < depth; ++i)
        b.frame(i);
    b.frame(0xff);
    check(b.dut.rx_available && b.dut.rx_error, "reset test setup");
    b.bus(true, false, 0);
    for (unsigned i = 0; i < tx_depth; ++i)
        b.bus(true, false, 0xff);
    check(!b.dut.tx_ready, "expected full TX queue before reset");
    b.bit(false, period * 2);
    b.reset();
    b.wire.clear();
    b.idle((tx_depth + 1) * (character + 1) + period);
    check(b.bus(false, true) == ready, "reset discarded buffered work");
    b.check_tx({});
    b.dut.final();
    ctx.coveragep()->write(argv[1]);
}
