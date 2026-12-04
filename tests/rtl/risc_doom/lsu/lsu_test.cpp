#include "Vrisc_doom_lsu.h"
#include "verilated_cov.h"
#include <array>
#include <cstdint>
#include <cstdlib>
#include <iostream>
#include <optional>
#include <random>
#include <string_view>
#include <unordered_map>

namespace
{
struct Operation
{
    bool store;
    unsigned code;
    uint32_t address;
    uint32_t data = 0;
};

struct Inputs
{
    std::optional<Operation> issue;
    bool req_ready = false;
    bool respond = false;
    bool out_ready = false;
    bool reset = false;
};

struct Delays
{
    unsigned request = 0;
    unsigned response = 0;
    unsigned completion = 0;
};

struct BusRequest
{
    uint32_t address;
    unsigned mask;
    uint32_t data;
    bool write;
};

enum class Phase
{
    Request,
    Response,
    Completion,
};

struct Expected
{
    Operation operation;
    unsigned width;
    bool illegal;
    bool misaligned;
    Phase phase;
    uint32_t result = 0;
};

class LsuTest
{
  public:
    explicit LsuTest(VerilatedContext &context) : dut(&context)
    {
    }

    void run()
    {
        scenario = "initial reset with issue asserted";
        reset();

        scenario = "all encodings and address lanes at the top of memory";
        for (bool store : {false, true})
            for (unsigned code = 0; code < 16; ++code)
                for (unsigned lane = 0; lane < 4; ++lane)
                    execute({store, code, 0xfffffffcu + lane, 0x72c5a63bu});

        scenario = "signed and unsigned loads at their sign boundaries";
        seed_word(0x80000000u, 0x807f8000u);
        for (unsigned lane = 0; lane < 4; ++lane)
        {
            execute({false, 0, 0x80000000u + lane});
            execute({false, 3, 0x80000000u + lane});
        }
        seed_word(0x80000000u, 0x80007fffu);
        for (unsigned lane : {0u, 2u})
        {
            execute({false, 1, 0x80000000u + lane});
            execute({false, 4, 0x80000000u + lane});
        }
        execute({false, 2, 0x80000000u});

        scenario = "MMIO masks, stalled handshakes, and competing issue";
        const Operation next{false, 4, io_word + 2};
        launch({false, 0, io_word + 1});
        wait_for_request();
        accept_request(5, next);
        respond(6, next);
        finish(7, next);
        launch(next);
        accept_request(0);
        respond(0);
        finish(0);
        execute({true, 0, io_word + 3, 0x0000004du}, {5, 6, 7});
        execute({true, 1, io_word, 0x000081abu}, {4, 3, 2});
        execute({true, 2, io_word + 1, 0x11223344u}, {1, 1, 3});
        execute({false, 15, io_word + 1}, {1, 1, 3});
        expect(io_reads == std::array<unsigned, 4>{0, 1, 1, 1},
               "MMIO read touched lanes outside the accepted masks");
        expect(io_writes == std::array<unsigned, 4>{1, 1, 0, 1},
               "MMIO write touched lanes outside the accepted masks");

        scenario = "reset wins over a stalled store offer";
        seed_word(io_word, 0xa0785634u);
        launch({true, 2, io_word, 0xfedcba98u});
        wait_for_request();
        reset();
        expect_word(io_word, 0xa0785634u);
        expect(io_writes == std::array<unsigned, 4>{1, 1, 0, 1},
               "reset edge accepted a stalled store");
        execute({false, 2, io_word});

        scenario = "reset cancels acknowledgment and preserves store bytes";
        launch({true, 1, io_word + 2, 0x0000d1e2u});
        accept_request(0);
        reset(true);
        expect_word(io_word, 0xd1e25634u);
        expect(io_writes == std::array<unsigned, 4>{1, 1, 1, 2},
               "reset duplicated or undid an accepted store");
        execute({false, 1, io_word + 2});

        scenario = "reset cancels a pending read with no response on the edge";
        launch({false, 2, io_word});
        accept_request(0);
        reset();
        execute({false, 2, 0u});

        scenario = "reset discards a buffered result and a buffered fault";
        launch({false, 0, io_word + 3});
        accept_request(0);
        respond(0);
        wait_for_completion();
        reset();
        launch({false, 2, io_word + 1});
        wait_for_completion();
        reset();
        execute({false, 4, io_word});

        scenario = "seeded loads, stores, stalls, and byte patterns";
        std::mt19937 rng(0xa71f0e5u);
        for (unsigned index = 0; index < 768; ++index)
        {
            const bool store = (rng() & 1u) != 0;
            const unsigned code =
                static_cast<unsigned>(rng() % ((index & 3u) ? 5u : 16u));
            const uint32_t address = rng();
            const uint32_t data = rng();
            const Delays delays{static_cast<unsigned>(rng() % 4u),
                                static_cast<unsigned>(rng() % 5u),
                                static_cast<unsigned>(rng() % 4u)};
            execute({store, code, address, data}, delays);
        }
        tick({{}, true, false, true});
        dut.final();
    }

  private:
    static constexpr unsigned wait_limit = 16;
    static constexpr uint32_t io_word = 0x40000000u;

    void expect(bool condition, std::string_view message) const
    {
        if (!condition)
        {
            std::cerr << scenario << ", cycle " << cycle << ": " << message
                      << '\n';
            std::exit(1);
        }
    }

    void expect_value(uint32_t value, uint32_t expected,
                      std::string_view name) const
    {
        if (value != expected)
        {
            std::cerr << scenario << ", cycle " << cycle << ": " << name
                      << " expected 0x" << std::hex << expected << ", got 0x"
                      << value << '\n';
            std::exit(1);
        }
    }

    uint8_t read_byte(uint32_t address) const
    {
        const auto byte = bytes.find(address);
        if (byte != bytes.end())
            return byte->second;
        const uint32_t mixed = (address ^ (address >> 16)) * 0x045d9f3bu;
        return static_cast<uint8_t>(mixed >> 16);
    }

    void seed_word(uint32_t address, uint32_t word)
    {
        for (unsigned lane = 0; lane < 4; ++lane)
            bytes[address + lane] = static_cast<uint8_t>(word >> (8u * lane));
    }

    void expect_word(uint32_t address, uint32_t expected) const
    {
        for (unsigned lane = 0; lane < 4; ++lane)
            expect_value(read_byte(address + lane),
                         (expected >> (8u * lane)) & 0xffu, "memory byte");
    }

    Expected predict(Operation operation) const
    {
        constexpr std::array<unsigned, 5> widths{1, 2, 4, 1, 2};
        const bool illegal = operation.code >= (operation.store ? 3u : 5u);
        const unsigned width = illegal ? 0u : widths[operation.code];
        const bool misaligned = !illegal && operation.address % width != 0;
        Expected expected{operation, width, illegal, misaligned,
                          illegal || misaligned ? Phase::Completion
                                                : Phase::Request};
        if (!operation.store && expected.phase == Phase::Request)
        {
            uint32_t place = 1;
            for (unsigned offset = 0; offset < width; ++offset)
            {
                expected.result +=
                    place * read_byte(operation.address + offset);
                place *= 256u;
            }
            if (operation.code < 2 && expected.result >= place / 2u)
                expected.result -= place;
        }
        return expected;
    }

    void check_request(BusRequest bus) const
    {
        expect(pending && pending->phase == Phase::Request,
               "request without a legal aligned operation awaiting acceptance");
        const auto &operation = pending->operation;
        expect_value(bus.address, operation.address & ~3u, "bus address");
        expect_value(bus.write, operation.store, "bus write flag");
        unsigned mask = 0;
        for (unsigned offset = 0; offset < pending->width; ++offset)
        {
            const unsigned lane = (operation.address + offset) % 4u;
            mask |= 1u << lane;
            if (operation.store)
                expect_value((bus.data >> (8u * lane)) & 0xffu,
                             (operation.data >> (8u * offset)) & 0xffu,
                             "store byte on active lane");
        }
        expect_value(bus.mask, mask, "bus byte mask");

        if (held_request)
        {
            expect_value(bus.address, held_request->address,
                         "held bus address");
            expect_value(bus.mask, held_request->mask, "held bus byte mask");
            expect_value(bus.data, held_request->data, "held bus data");
            expect_value(bus.write, held_request->write, "held bus write flag");
        }
    }

    void accept_bus(BusRequest bus)
    {
        std::array<uint8_t, 4> expected_bytes;
        const auto &operation = pending->operation;
        for (unsigned lane = 0; lane < 4; ++lane)
        {
            const uint32_t address = bus.address + lane;
            expected_bytes[lane] = read_byte(address);
            if (bus.write && address >= operation.address &&
                address - operation.address < pending->width)
                expected_bytes[lane] = static_cast<uint8_t>(
                    operation.data >> (8u * (address - operation.address)));
        }

        // Poison inactive read lanes and return nonzero store acknowledgments.
        response = bus.write ? 0xdeadbeefu : noise();
        for (unsigned lane = 0; lane < 4; ++lane)
        {
            if (!(bus.mask & (1u << lane)))
                continue;
            const uint32_t address = bus.address + lane;
            const unsigned shift = 8u * lane;
            if (bus.write)
                bytes[address] = static_cast<uint8_t>(bus.data >> shift);
            else
                response = (response & ~(0xffu << shift)) |
                           (static_cast<uint32_t>(read_byte(address)) << shift);
            if (bus.address == io_word)
                ++(bus.write ? io_writes : io_reads)[lane];
        }
        for (unsigned lane = 0; lane < 4; ++lane)
            expect_value(read_byte(bus.address + lane), expected_bytes[lane],
                         "memory byte after request acceptance");
    }

    void tick(const Inputs &inputs = {})
    {
        const Operation issue = inputs.issue.value_or(Operation{
            (noise() & 1u) != 0, static_cast<unsigned>(noise() & 15u),
            static_cast<uint32_t>(noise()), static_cast<uint32_t>(noise())});
        dut.clk = 0;
        dut.reset = inputs.reset;
        dut.issue_valid = inputs.issue.has_value();
        dut.issue_store = issue.store;
        dut.issue_operation = issue.code;
        dut.issue_addr = issue.address;
        dut.issue_data = issue.data;
        dut.req_ready = inputs.req_ready;
        dut.rsp_valid = inputs.respond;
        dut.rsp_data = inputs.respond ? response : noise();
        dut.out_ready = inputs.out_ready;
        dut.eval();

        if (inputs.reset)
        {
            expect(!dut.issue_ready && !dut.req_valid && !dut.out_valid,
                   "reset left a handshake enabled");
            pending.reset();
            held_request.reset();
            held_output = false;
        }
        else
        {
            check_transactions(inputs);
        }
        dut.clk = 1;
        dut.eval();
        ++cycle;
    }

    void check_transactions(const Inputs &inputs)
    {
        expect(!pending || !dut.issue_ready,
               "issue ready with an unfinished operation");
        if (inputs.issue && dut.issue_ready)
            pending = predict(*inputs.issue);

        if (held_request)
            expect(dut.req_valid, "stalled request lost valid");
        if (dut.req_valid)
        {
            const BusRequest request{dut.req_addr, dut.req_mask, dut.req_data,
                                     dut.req_write != 0};
            check_request(request);
            if (inputs.req_ready)
            {
                accept_bus(request);
                pending->phase = Phase::Response;
                held_request.reset();
            }
            else
            {
                held_request = request;
            }
        }
        if (inputs.respond)
        {
            expect(pending && pending->phase == Phase::Response,
                   "test supplied an unsolicited response");
            expect(dut.out_valid,
                   "response was not offered on its arrival edge");
            pending->phase = Phase::Completion;
        }

        if (held_output)
            expect(dut.out_valid, "stalled completion lost valid");
        if (dut.out_valid)
        {
            expect(pending && pending->phase == Phase::Completion,
                   "completion without a fault or a bus response");
            expect_value(dut.out_addr, pending->operation.address,
                         "effective address");
            expect_value(dut.out_illegal, pending->illegal, "illegal flag");
            expect_value(dut.out_misaligned, pending->misaligned,
                         "misaligned flag");
            expect_value(dut.out_data, pending->result, "completion data");
            if (inputs.out_ready)
                pending.reset();
        }
        held_output = dut.out_valid && !inputs.out_ready;
    }

    void reset(bool respond = false)
    {
        tick({Operation{true, 2, io_word, 0x44332211u}, true, respond, true,
              true});
        tick({{}, true, false, true});
        expect(dut.issue_ready, "issue did not recover after reset");
    }

    void launch(Operation operation)
    {
        expect(!pending, "test attempted to issue with work outstanding");
        tick({operation});
        expect(pending.has_value(), "idle unit did not accept issue");
    }

    void wait_for_request()
    {
        for (unsigned cycle = 0; !held_request && cycle < wait_limit; ++cycle)
            tick();
        expect(held_request.has_value(), "timed out waiting for request offer");
    }

    void accept_request(unsigned delay, std::optional<Operation> next = {})
    {
        if (delay)
            wait_for_request();
        for (unsigned cycle = 0; cycle < delay; ++cycle)
            tick({next});
        for (unsigned cycle = 0;
             pending->phase == Phase::Request && cycle < wait_limit; ++cycle)
            tick({next, true});
        expect(pending->phase == Phase::Response,
               "timed out waiting for request acceptance");
    }

    void respond(unsigned delay, std::optional<Operation> next = {},
                 bool ready = false)
    {
        for (unsigned cycle = 0; cycle < delay; ++cycle)
            tick({next, true});
        tick({next, true, true, ready});
    }

    void wait_for_completion(std::optional<Operation> next = {})
    {
        for (unsigned cycle = 0; !held_output && cycle < wait_limit; ++cycle)
            tick({next, true});
        expect(held_output, "timed out waiting for completion offer");
    }

    void finish(unsigned delay, std::optional<Operation> next = {})
    {
        if (delay)
            wait_for_completion(next);
        for (unsigned cycle = 0; cycle < delay; ++cycle)
            tick({next, true});
        for (unsigned cycle = 0; pending && cycle < wait_limit; ++cycle)
            tick({next, true, false, true});
        expect(!pending, "timed out waiting for completion transfer");
    }

    void execute(Operation operation, Delays delays = {})
    {
        launch(operation);
        if (pending->phase == Phase::Request)
        {
            accept_request(delays.request);
            respond(delays.response, {}, delays.completion == 0);
        }
        finish(delays.completion);
    }

    Vrisc_doom_lsu dut;
    std::mt19937 noise{0x12345678u};
    std::unordered_map<uint32_t, uint8_t> bytes;
    std::array<unsigned, 4> io_reads{};
    std::array<unsigned, 4> io_writes{};
    std::optional<Expected> pending;
    std::optional<BusRequest> held_request;
    uint32_t response = 0;
    bool held_output = false;
    unsigned cycle = 0;
    std::string_view scenario;
};
} // namespace

int main(int argc, char **argv)
{
    if (argc != 2)
        return 2;
    VerilatedContext context;
    context.threads(1);
    LsuTest test(context);
    test.run();
    context.coveragep()->write(argv[1]);
}
