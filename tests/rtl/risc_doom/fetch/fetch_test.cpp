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

        scenario = "first offer takes the redirect target on the same edge";
        reset({});
        wait_for_request(0);
        expect(tick({true, true, 0x100u}),
               "target was not offered on an idle redirect edge");
        const Inputs target_response{false, true, {}, 0xdeadbeefu};
        drive(target_response);
        expect_output(0x100u, *target_response.response);
        tick(target_response);
        wait_for_request(0x104u);

        scenario = "sequential fetch and output backpressure";
        reset({true, true, 0x80000000u});
        take_request(0);
        tick({true, true});
        tick({true, true});
        tick({false, false, {}, 0xdeadbeefu});
        wait_for_output(0, 0xdeadbeefu);
        tick();
        tick();
        expect_output(0, 0xdeadbeefu);
        tick({false, true});

        scenario = "redirects during a held request and its delayed response";
        wait_for_request(4);
        expect(tick({false, true, 0x100u}),
               "held request disappeared when redirected");
        tick({false, true, 0x200u});
        tick({true, true, 0x300u});
        tick({true, true, 0x400u});
        tick({true, true});
        tick({false, true, {}, 0x12345678u});

        scenario = "redirect on acceptance of a held request";
        wait_for_request(0x400u);
        expect(tick({true, true, 0x500u}),
               "held request disappeared on redirect and acceptance");
        tick({false, true, {}, 0xabcdef01u});

        scenario = "redirect to the address already in flight";
        take_request(0x500u);
        tick({false, true, 0x500u});
        tick({false, true, {}, 0x76543210u});

        scenario = "redirect on a fresh response";
        take_request(0x500u);
        expect(
            tick({true, false, 0x600u, 0xc001c0deu}),
            "target did not replace the stale response while decode stalled");

        scenario = "redirect discards buffered output and PC wraps";
        tick({false, false, {}, 0x11223344u});
        wait_for_output(0x600u, 0x11223344u);
        expect(tick({false, false, 0xfffffffcu}),
               "target did not replace a buffered word while decode stalled");
        take_request(0xfffffffcu);
        tick({false, false, {}, 0x55667788u});
        wait_for_output(0xfffffffcu, 0x55667788u);
        tick({false, true});
        take_request(0);
        tick({false, false, {}, 0x99aabbccu});
        wait_for_output(0, 0x99aabbccu);
        tick({false, true});

        scenario = "redirect replaces a buffered word while decode is stalled";
        reset({});
        take_request(0);
        tick({false, false, {}, 0xdeadbeefu});
        wait_for_output(0, 0xdeadbeefu);
        tick({false, false, 0x100u});
        wait_for_request(0x100u);
        tick();
        // Two redirects leave the same address as the held request. That
        // request is still stale and cannot satisfy the latest redirect.
        tick({false, true, 0x200u});
        tick({false, false, 0x100u});
        tick({true, false});
        tick({false, false, {}, 0xabcdef01u});
        take_request(0x100u);
        tick({false, false, {}, 0x12345678u});
        wait_for_output(0x100u, 0x12345678u);
        tick({false, true});

        scenario = "reset cancels a stalled request, an outstanding read, and "
                   "buffered output";
        wait_for_request(0x104u);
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

        scenario = "seeded memory delays, redirects, resets, and backpressure";
        std::mt19937 rng(0x5eed);
        for (unsigned i = 0; i < 4096; ++i)
        {
            Inputs inputs;
            inputs.req_ready = (rng() % 4) != 0;
            inputs.out_ready = (rng() % 4) == 0;
            if ((rng() % 7) == 0)
                inputs.redirect = rng() & 0xfffffffcu;
            if (outstanding && (rng() % 4) == 0)
                inputs.response = rng();
            inputs.reset = (rng() % 61) == 0;
            inputs.inactive_pc = rng();
            inputs.inactive_data = rng();
            tick(inputs);
        }

        if (outstanding)
            tick({false, true, {}, rng()});
        for (unsigned i = 0; i < wait_limit; ++i)
            tick({false, true});
        expect(returned.empty(), "output stopped making progress");
        dut.final();
    }

  private:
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
            outstanding.reset();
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
            if (outstanding)
                outstanding->stale = true;
            returned.clear();
            held_output = false;
        }

        if (inputs.response)
        {
            expect(outstanding.has_value(),
                   "test supplied an unsolicited response");
            if (!outstanding->stale)
                returned.push_back({outstanding->pc, *inputs.response});
            outstanding.reset();
        }

        if (dut.req_valid)
        {
            Request request{dut.req_addr,
                            held_request && (held_request->stale ||
                                             inputs.redirect.has_value())};
            if (inputs.req_ready)
            {
                expect(!outstanding, "accepted multiple outstanding requests");
                outstanding = request;
                if (!request.stale)
                    next_pc = request.pc + 4u;
                held_request.reset();
            }
            else
            {
                held_request = request;
            }
        }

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
    std::optional<Request> outstanding;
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
