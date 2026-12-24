#include "Vrisc_doom_fetch.h"
#include "verilated_cov.h"
#include <cstdint>
#include <cstdlib>
#include <deque>
#include <iostream>
#include <optional>
#include <random>
#include <string_view>

struct Lookup
{
    bool hit = false;
    bool taken = false;
    uint32_t target = 0;
};

struct Inputs
{
    bool req_ready = false;
    bool out_ready = false;
    std::optional<uint32_t> redirect;
    std::optional<uint32_t> response;
    Lookup lookup{};
    bool reset = false;
    uint32_t inactive_pc = 0;
    uint32_t inactive_data = 0;
};

struct Request
{
    uint32_t pc;
    bool stale;
    bool hit = false;
    bool taken = false;
    uint32_t next = 0;
};

struct Packet
{
    Request request;
    uint32_t instruction;
};

class FetchTest
{
  public:
    explicit FetchTest(VerilatedContext &context) : dut(&context)
    {
    }

    void run()
    {
        if (TEST_PIPELINED)
            pipelined_protocol();
        else
            serial_protocol();
        if (TEST_PREDICTION)
            prediction_protocol();

        scenario = "seeded memory delays, redirects, resets, and backpressure";
        std::mt19937 rng(0x5eed);
        std::mt19937 lookups(0x1ced);
        for (unsigned i = 0; i < 4096; ++i)
        {
            Inputs inputs;
            inputs.req_ready = (rng() % 4) != 0;
            inputs.out_ready = (rng() % 4) == 0;
            if ((rng() % 7) == 0)
                inputs.redirect = rng() & 0xfffffffcu;
            if (!outstanding.empty() && (rng() % 4) == 0)
                inputs.response = rng();
            inputs.reset = (rng() % 61) == 0;
            inputs.inactive_pc = rng();
            inputs.inactive_data = rng();
            // A predictor may change even while the address is held.
            inputs.lookup = {bool(lookups() & 1), bool(lookups() & 1),
                             uint32_t(lookups()) & ~3u};
            tick(inputs);
        }

        while (!outstanding.empty())
            tick({false, true, {}, rng()});
        for (unsigned i = 0; i < wait_limit; ++i)
            tick({false, true});
        expect(returned.empty(), "output stopped making progress");
        dut.final();
    }

  private:
    static constexpr unsigned capacity = TEST_PIPELINED ? TEST_DEPTH : 1;

    void fill_window()
    {
        for (unsigned i = 0; i < capacity; ++i)
            expect(tick({true, false}), "missed a free fetch credit");
        expect(!tick({true, false}), "exceeded fetch window");
    }

    void pipelined_protocol()
    {
        scenario = "one instruction per clock with delayed memory";
        reset({});
        // Registered credits require one spare slot to keep issuing on
        // every reply. At depth five this models four-cycle Arty fetches.
        for (unsigned i = 1; i < capacity; ++i)
            expect(tick({true, true}), "gap while filling the pipeline");
        for (uint32_t pc = 0; pc < 256; pc += 4)
        {
            Inputs inputs{true, true, {}, pc ^ 0x12345678u};
            drive(inputs);
            expect_output(pc, *inputs.response);
            expect(tick(inputs), "next fetch missed the response edge");
        }

        scenario = "first offer uses the selected redirect timing";
        reset({});
        wait_for_request(0);
        expect(tick({true, true, 0x100u}) == bool(TEST_REDIRECT_OFFER),
               "wrong offer timing on an idle redirect edge");
        if (!TEST_REDIRECT_OFFER)
            take_request(0x100u);
        const Inputs target_response{false, true, {}, 0xdeadbeefu};
        drive(target_response);
        expect_output(0x100u, *target_response.response);
        tick(target_response);
        wait_for_request(0x104u);

        scenario = "all reservations absorb late returns and a decode stall";
        reset({});
        fill_window();
        for (unsigned i = 0; i < capacity; ++i)
            expect(!tick({true, false, {}, 0x11u + i}),
                   "returned credit too early");
        for (unsigned i = 0; i < capacity; ++i)
        {
            drive({});
            expect_output(4 * i, 0x11u + i);
            expect(tick({true, true}) == (i != 0),
                   "credit did not return one cycle after consumption");
        }

        scenario = "full batches wrap through the instruction FIFO";
        reset({});
        std::mt19937 words(0x12345678);
        for (unsigned batch = 0; batch < 64; ++batch)
        {
            fill_window();
            for (unsigned i = 0; i < capacity; ++i)
                tick({false, false, {}, words()});
            for (unsigned i = 0; i < capacity; ++i)
                tick({false, true});
            expect(returned.empty(), "failed to drain the full batch");
        }

        scenario =
            "latest redirect wins across delayed responses and held offers";
        reset({});
        for (unsigned i = 1; i < capacity; ++i)
            expect(tick({true, false}), "gap before the held request");
        tick({false, false}); // Stall the last offer across a redirect.
        tick({false, true, 0x100u});
        tick({true, true, 0x200u});
        expect(!tick({true, true, 0x300u, 0x33u}),
               "target used an unregistered credit");
        take_request(0x300u);
        // All remaining replies, including the held request, are stale.
        for (unsigned i = 1; i < capacity; ++i)
            tick({true, true, {}, 0x44u + i});
        tick({false, false, {}, 0x55u});
        wait_for_output(0x300u, 0x55u);

        scenario = "same-address redirect suppresses an old response";
        reset({});
        take_request(0);
        expect(tick({true, false, 0u, 0x11u}) == bool(TEST_REDIRECT_OFFER),
               "wrong offer timing with an old response");
        if (!TEST_REDIRECT_OFFER)
            take_request(0);
        tick({false, false, {}, 0x22u});
        wait_for_output(0, 0x22u);

        scenario = "redirect discards a full buffer and wraps PC";
        reset({});
        fill_window();
        for (unsigned i = 0; i < capacity; ++i)
            tick({false, false, {}, 0x11u + i});
        expect(tick({true, false, 0xfffffffcu}) == bool(TEST_REDIRECT_OFFER),
               "wrong offer timing with buffered words");
        if (!TEST_REDIRECT_OFFER)
            take_request(0xfffffffcu);
        expect(tick({true, true, {}, 0x33u}), "wrapped PC was not issued");
        tick({false, true, {}, 0x44u});

        scenario = "reset cancels a stalled request, an outstanding read, and "
                   "buffered output";
        reset({});
        wait_for_request(0);
        tick();
        reset({true, true});
        take_request(0);
        reset({true, true});
        take_request(0);
        reset({true, true, 0x700u, 0x1234abcdu});
        take_request(0);
        tick({false, false, {}, 0x2468ace0u});
        wait_for_output(0, 0x2468ace0u);
        reset({false, true});
        take_request(0);
        tick({false, false, {}, 0x5a5aa5a5u});
        wait_for_output(0, 0x5a5aa5a5u);
        tick({false, true});
    }

    void prediction_protocol()
    {
        constexpr Lookup device{true, true, 0x40000000u};
        constexpr Lookup fallthrough{true, false, 0xfffffffcu};
        scenario = "acceptance samples the lookup and redirects override it";
        reset({});
        tick({false, false, {}, {}, fallthrough});
        tick({true, false, {}, {}, device});
        wait_for_request(device.target);
        tick({true, true, {}, 0x11u, fallthrough});
        // The device read is outstanding. A redirect starts a new stream
        // without taking the old PC's hit. Zero is the unmapped fetch reply.
        tick({true, false, 0x100u, {}, device});
        tick({false, true, {}, 0});
        tick({false, true, {}, 0x22u});
        wait_for_request(0x104u);

        scenario = "held wrong-path request drains without metadata";
        reset({});
        tick({true, true, {}, {}, device});
        tick({false, true, {}, 0x33u});
        tick({true, true, 0x200u, {}, device});
        tick({true, false, {}, 0, fallthrough});
        tick({false, false, {}, 0x44u, device});
        wait_for_output(0x200u, 0x44u);
        tick({false, false, {}, {}, device});
        tick({false, true});
        wait_for_request(0x204u);

        scenario = "buffered fault is discarded on a same-PC redirect";
        reset({});
        tick({true, true, {}, {}, device});
        tick({true, true, {}, 0x55u, device});
        tick({false, false, {}, 0, device});
        wait_for_output(device.target, 0);
        tick({true, true, device.target, {}, device});
        tick({true, true, {}, 0, fallthrough});
        tick({false, true, {}, 0x66u});

        scenario = "successors wrap the metadata ring independently of PCs";
        reset({});
        take_request(0);
        for (Lookup lookup : {Lookup{true, true, 0xfffffffcu},
                              Lookup{true, true, 0}, Lookup{false, true, 4}})
            for (unsigned i = 0; i < 2 * capacity; ++i)
                tick({true, true, {}, 0x100u + i, lookup});
        reset({true, true, 0x100u, 0, device});
        take_request(0);
    }

    void serial_protocol()
    {
        scenario =
            "serial fetch buffers each response and inserts one idle edge";
        reset({});
        take_request(0);
        const Inputs response{true, true, {}, 0x11223344u};
        drive(response);
        expect(!dut.out_valid, "serial response bypassed the buffer");
        expect(!tick(response), "second request while serial response arrived");
        drive({});
        expect_output(0, *response.response);
        expect(!tick({true, true}), "serial request while decode consumed");
        expect(!tick({true, true}), "serial request on the idle edge");
        take_request(4);

        scenario = "serial redirect replaces the target on the selected edge";
        reset({});
        wait_for_request(0);
        expect(tick({true, true, 0x100u}) == bool(TEST_REDIRECT_OFFER),
               "wrong serial redirect offer timing");
        if (!TEST_REDIRECT_OFFER)
            take_request(0x100u);
        tick({false, false, {}, 0x5678u});
        wait_for_output(0x100u, 0x5678u);
        tick({false, true});

        scenario =
            "serial redirect drains a stale held offer before the target";
        reset({});
        tick({false, false});
        tick({false, true, 0x200u});
        tick({true, true, 0x300u});
        expect(!tick({true, true, {}, 0x9999u}),
               "serial target overtook the stale response");
        expect(!tick({true, true}), "stale response skipped the idle edge");
        take_request(0x300u);
        tick({false, false, {}, 0x9876u});
        wait_for_output(0x300u, 0x9876u);
        tick({false, true});
    }

    static constexpr unsigned wait_limit = 16;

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

    void drive(const Inputs &inputs)
    {
        dut.clk = 0;
        dut.reset = inputs.reset;
        dut.redirect_valid = inputs.redirect.has_value();
        dut.redirect_pc = inputs.redirect.value_or(inputs.inactive_pc);
        dut.lookup_hit = inputs.lookup.hit;
        dut.lookup_taken = inputs.lookup.taken;
        dut.lookup_target = inputs.lookup.target >> 2;
        dut.req_ready = inputs.req_ready;
        dut.rsp_valid = inputs.response.has_value();
        dut.rsp_data = inputs.response.value_or(inputs.inactive_data);
        dut.out_ready = inputs.out_ready;
        dut.eval();
    }

    bool tick(const Inputs &inputs = {})
    {
        drive(inputs);
        const bool request_visible = dut.req_valid;
        if (inputs.reset)
        {
            expect(!dut.req_valid && !dut.out_valid && !dut.lookup_advance,
                   "reset left a request, output or lookup active");
            next_pc = 0;
            held_request.reset();
            outstanding.clear();
            returned.clear();
            held_output = false;
        }
        else
        {
            check_transactions(inputs);
        }
        dut.clk = 1;
        dut.eval();
        ++cycle;
        return request_visible;
    }

    void check_transactions(const Inputs &inputs)
    {
        expect_value(dut.lookup_pc << 2, next_pc, "lookup PC");
        const bool stale =
            held_request && (held_request->stale || inputs.redirect);
        expect(bool(dut.lookup_advance) ==
                   (dut.req_valid && inputs.req_ready && !stale),
               "lookup advanced without a live acceptance or missed one");
        if (TEST_PIPELINED)
        {
            const auto used =
                outstanding.size() + (inputs.redirect ? 0 : returned.size());
            const bool can_offer = !inputs.redirect || TEST_REDIRECT_OFFER;
            expect(bool(dut.req_valid) ==
                       (held_request || (can_offer && used < capacity)),
                   "incorrect offer for the registered fetch credits");
        }
        if (held_request)
            expect(dut.req_valid, "stalled request lost valid");
        if (dut.req_valid)
            expect_value(dut.req_addr,
                         held_request ? held_request->pc
                                      : inputs.redirect.value_or(next_pc),
                         "request address");

        if (inputs.redirect)
        {
            expect(!dut.out_valid, "redirect left an output valid");
            next_pc = *inputs.redirect;
            for (auto &request : outstanding)
                request.stale = true;
            returned.clear();
            held_output = false;
        }

        const bool had_returned = !returned.empty();
        if (inputs.response)
        {
            expect(!outstanding.empty(),
                   "test supplied an unsolicited response");
            if (!outstanding.front().stale)
                returned.push_back({outstanding.front(), *inputs.response});
            outstanding.pop_front();
        }

        if (dut.req_valid)
        {
            Request request{dut.req_addr, stale};
            if (inputs.req_ready)
            {
                if (!request.stale)
                {
                    request.hit = TEST_PREDICTION && !inputs.redirect &&
                                  inputs.lookup.hit;
                    request.taken = request.hit && inputs.lookup.taken;
                    request.next =
                        request.taken ? inputs.lookup.target : request.pc + 4u;
                    next_pc = request.next;
                }
                outstanding.push_back(request);
                held_request.reset();
            }
            else
            {
                held_request = request;
            }
        }

        const bool word_available =
            TEST_PIPELINED ? !returned.empty() : had_returned;
        expect(bool(dut.out_valid) == (!inputs.redirect && word_available),
               "missing or stale output");
        if (held_output)
            expect(dut.out_valid, "stalled output lost valid");
        if (dut.out_valid)
        {
            expect(!returned.empty(), "output without a fresh response");
            const auto &packet = returned.front();
            expect_output(packet.request.pc, packet.instruction);
            expect_value(dut.out_hit, packet.request.hit, "lookup hit");
            expect_value(dut.out_taken, packet.request.taken, "prediction");
            expect_value(dut.out_next, packet.request.next, "successor PC");
            if (inputs.out_ready)
                returned.pop_front();
        }
        held_output = dut.out_valid && !inputs.out_ready;
        expect(outstanding.size() + returned.size() +
                       held_request.has_value() <=
                   capacity,
               "offered a read without a reservation");
    }

    void reset(Inputs inputs)
    {
        inputs.reset = true;
        tick(inputs);
    }

    void wait_for_request(uint32_t pc)
    {
        // Leave the first visible offer unclocked so the driver can redirect
        // before it is accepted or recorded as stalled.
        drive({});
        for (unsigned i = 0; !dut.req_valid && i < wait_limit; ++i)
        {
            tick();
            drive({});
        }
        expect(dut.req_valid, "timed out waiting for request");
        expect_value(dut.req_addr, pc, "request address");
    }

    void take_request(uint32_t pc)
    {
        wait_for_request(pc);
        expect(tick({true, false}), "request disappeared when ready asserted");
    }

    void expect_output(uint32_t pc, uint32_t instruction) const
    {
        expect(dut.out_valid, "output is missing");
        expect_value(dut.out_pc, pc, "output PC");
        expect_value(dut.out_instruction, instruction, "output instruction");
    }

    void wait_for_output(uint32_t pc, uint32_t instruction)
    {
        drive({});
        for (unsigned i = 0; !dut.out_valid && i < wait_limit; ++i)
        {
            tick();
            drive({});
        }
        expect(dut.out_valid, "timed out waiting for output");
        expect_output(pc, instruction);
    }

    Vrisc_doom_fetch dut;
    unsigned cycle = 0;
    std::string_view scenario;
    uint32_t next_pc = 0;
    std::optional<Request> held_request;
    std::deque<Request> outstanding;
    std::deque<Packet> returned;
    bool held_output = false;
};

int main(int argc, char **argv)
{
    if (argc != 2)
        return 2;
    VerilatedContext context;
    context.threads(1);
    FetchTest test(context);
    test.run();
    context.coveragep()->write(argv[1]);
}
