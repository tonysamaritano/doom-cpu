#include "Vrisc_doom_fetch.h"
#include "verilated_cov.h"
#include <cstdint>
#include <cstdlib>
#include <deque>
#include <iostream>
#include <optional>
#include <random>
#include <string_view>

struct Inputs
{
    bool req_ready = false;
    bool out_ready = false;
    std::optional<uint32_t> redirect;
    std::optional<uint32_t> response;
    bool reset = false;
    uint32_t inactive_pc = 0;
    uint32_t inactive_data = 0;
};

struct Request
{
    uint32_t pc;
    bool stale;
};

struct Packet
{
    uint32_t pc;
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

        scenario = "seeded memory delays, redirects, resets, and backpressure";
        std::mt19937 rng(0x5eed);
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
    void pipelined_protocol()
    {
        scenario = "one instruction per clock";
        reset({});
        take_request(0);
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

        scenario = "two reservations absorb late returns and a decode stall";
        reset({});
        take_request(0);
        take_request(4);
        expect(!tick({true, false}), "exceeded fetch window");
        expect(!tick({true, false, {}, 0x11u}), "returned credit too early");
        tick({false, false, {}, 0x22u});
        expect_output(0, 0x11u);
        tick({false, true});
        drive({});
        expect_output(4, 0x22u);
        expect(tick({true, true}), "registered credit did not return");

        scenario =
            "latest redirect wins across delayed responses and held offers";
        reset({});
        take_request(0);
        tick({false, false}); // Hold the offer for PC 4.
        tick({false, true, 0x100u});
        tick({true, true, 0x200u});
        tick({true, true, 0x300u, 0x33u}); // Drain PC 0.
        take_request(0x300u);
        tick({false, true, {}, 0x44u}); // Drain the stale held PC 4.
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

        scenario = "redirect discards two buffered words and wraps PC";
        reset({});
        take_request(0);
        take_request(4);
        tick({false, false, {}, 0x11u});
        tick({false, false, {}, 0x22u});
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
            expect(!dut.req_valid && !dut.out_valid,
                   "reset left a request or output valid");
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
                returned.push_back({outstanding.front().pc, *inputs.response});
            outstanding.pop_front();
        }

        if (dut.req_valid)
        {
            Request request{dut.req_addr,
                            held_request && (held_request->stale ||
                                             inputs.redirect.has_value())};
            if (inputs.req_ready)
            {
                outstanding.push_back(request);
                expect(outstanding.size() <= (TEST_PIPELINED ? 2u : 1u),
                       "accepted a read without a reservation");
                if (!request.stale)
                    next_pc = request.pc + 4u;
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
            expect_output(returned.front().pc, returned.front().instruction);
            if (inputs.out_ready)
                returned.pop_front();
        }
        held_output = dut.out_valid && !inputs.out_ready;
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
