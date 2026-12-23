#include "Vrisc_doom_muldiv.h"
#include "reference.hpp"
#include "verilated_cov.h"

#include <array>
#include <cstdint>
#include <cstdlib>
#include <initializer_list>
#include <iostream>
#include <optional>
#include <random>
#include <string_view>

namespace
{
using namespace arithmetic;

constexpr std::array<std::string_view, 8> names = {
    "MUL", "MULH", "MULHSU", "MULHU", "DIV", "DIVU", "REM", "REMU"};

constexpr unsigned multiply_latency = TEST_BOOTH4 ? 18 : 33;
constexpr unsigned divide_latency = 33;

unsigned latency(Request request)
{
    if (request.op == FixDiv && saturates(request))
        return 0;
    return request.op == FixMul || request.op < Div ? multiply_latency
                                                    : divide_latency;
}

void require(bool condition, const char *message)
{
    if (condition)
        return;
    std::cerr << message << '\n';
    std::exit(1);
}

void tick(Vrisc_doom_muldiv &dut)
{
    dut.clk = 0;
    dut.eval();
    dut.clk = 1;
    dut.eval();
    dut.clk = 0;
    dut.eval();
}

void drive(Vrisc_doom_muldiv &dut, Request request)
{
    dut.op = request.op;
    dut.lhs = request.lhs;
    dut.rhs = request.rhs;
#if !TEST_PIPELINED
    // Change the unused pipeline inputs while testing iterative requests.
    dut.multiply_op = (request.op & 7u) | ((request.lhs >> 28) & 8u);
    dut.multiply_lhs = ~request.lhs;
    dut.multiply_rhs = ~request.rhs;
    dut.multiply_advance = (request.lhs & 1u) != 0;
    dut.divide_pipe_advance = (request.lhs & 2u) != 0;
    dut.divide_pipe_valid = (request.rhs & 1u) != 0;
    dut.divide_pipe_reset = (request.rhs & 2u) != 0;
#endif
    dut.eval();
}

void accept(Vrisc_doom_muldiv &dut, Request request)
{
    dut.req_valid = 1;
    drive(dut, request);
    require(dut.req_ready, "Unit must accept a request while idle");
    tick(dut);
}

void await_result(Vrisc_doom_muldiv &dut, Request request)
{
    for (unsigned cycle = 0; cycle < latency(request); ++cycle)
    {
        require(!dut.req_ready && !dut.done,
                "Unit must backpressure requests throughout execution");
        tick(dut);
    }
    require(dut.req_ready && dut.done,
            "Unit must complete on time and become ready");
    const auto expected = reference(request);
    if (dut.result != expected)
    {
        const auto name = request.op == FixMul   ? "D.FIXMUL"
                          : request.op == FixDiv ? "D.FIXDIV"
                                                 : names[request.op];
        std::cerr << name << " lhs=0x" << std::hex << request.lhs << " rhs=0x"
                  << request.rhs << ": expected 0x" << expected << ", got 0x"
                  << dut.result << '\n';
        std::exit(1);
    }
}

void check(Vrisc_doom_muldiv &dut, Request request)
{
    require(!dut.done, "Unexpected completion before request");
    accept(dut, request);
    dut.req_valid = 0;
    const auto other_op = static_cast<Operation>(request.op ^ 15u);
    drive(dut, {other_op, ~request.lhs, ~request.rhs});
    await_result(dut, request);
    tick(dut);
    require(!dut.done && dut.req_ready, "Completion must be a single pulse");
}

template <typename Check>
void check_all(const Check &check_request, uint32_t lhs, uint32_t rhs)
{
    for (unsigned op = 0; op < names.size(); ++op)
        check_request({static_cast<Operation>(op), lhs, rhs});
    if (TEST_DFIX)
    {
        check_request({FixMul, lhs, rhs});
        check_request({FixDiv, lhs, rhs});
    }
}

template <typename Check> void edges(const Check &check_request)
{
    constexpr std::array<uint32_t, 16> values = {
        0,          1,          2,          3,          31,         32,
        33,         0x55555555, 0x7ffffffe, 0x7fffffff, 0x80000000, 0x80000001,
        0xaaaaaaaa, 0xfffffffd, 0xfffffffe, 0xffffffff};
    for (auto lhs : values)
        for (auto rhs : values)
            check_all(check_request, lhs, rhs);
    for (unsigned bit = 0; bit < 32; ++bit)
    {
        const auto one = uint32_t{1} << bit;
        check_all(check_request, one, 1);
        check_all(check_request, one - 1, one);
        check_all(check_request, UINT32_MAX, one);
        check_all(check_request, one, UINT32_MAX);
    }
}

template <typename Check> void random(const Check &check_request)
{
    std::mt19937 generator(0x52443332);
    for (unsigned trial = 0; trial < 2048; ++trial)
    {
        const uint32_t lhs = generator();
        const uint32_t rhs = generator();
        check_all(check_request, lhs, rhs);

        // Give division operands varied magnitudes so quotients exercise all
        // bits.
        const uint32_t small_rhs = rhs >> (trial % 32);
        const uint32_t signed_rhs = (trial & 32) ? 0u - small_rhs : small_rhs;
        check_request({Div, lhs, signed_rhs});
        check_request({Divu, lhs, small_rhs});
        check_request({Rem, lhs, signed_rhs});
        check_request({Remu, lhs, small_rhs});
        if (TEST_DFIX)
        {
            check_request({FixDiv, lhs, signed_rhs});
            const auto guard =
                static_cast<uint32_t>(std::abs(signed_word(lhs)) >> 14);
            // Check either side of the conservative saturation boundary,
            // including quotients that fit but still must clamp.
            check_request({FixDiv, lhs, guard});
            check_request({FixDiv, lhs, 0u - guard});
            check_request({FixDiv, lhs, guard + 1u});
            check_request({FixDiv, lhs, 0u - (guard + 1u)});
        }
    }
}

void reset(Vrisc_doom_muldiv &dut)
{
    dut.reset = 1;
    dut.eval();
    require(!dut.req_ready && !dut.done,
            "Reset must suppress ready and completion");
    tick(dut);
    dut.req_valid = 0;
    dut.reset = 0;
    dut.eval();
    require(dut.req_ready == !TEST_PIPELINED && !dut.done,
            "Reset must restore the configured iterative request state");
}

void protocol(Vrisc_doom_muldiv &dut)
{
    const Request mul{TEST_DFIX ? FixMul : Mulhsu, 0x87654321, 0xfedcba98};
    const Request div{TEST_DFIX ? FixDiv : Div, 0x81234567, 0x40000000};
    accept(dut, mul);
    // Hold the next request valid across backpressure and accept it as soon
    // as the unit raises ready alongside the previous completion.
    drive(dut, div);
    await_result(dut, mul);
    accept(dut, div);
    dut.req_valid = 0;
    dut.eval();
    await_result(dut, div);
    tick(dut);
    require(!dut.done && dut.req_ready, "Queued request must complete once");

    if (TEST_DFIX)
    {
        const Request positive{FixDiv, 0x40000000, 1};
        const Request negative{FixDiv, 0xc0000000, 1};
        // Hold a clamp through backpressure, then accept opposite clamps on
        // consecutive edges. Each result belongs to the preceding acceptance.
        accept(dut, mul);
        drive(dut, positive);
        await_result(dut, mul);
        accept(dut, positive);
        drive(dut, negative);
        await_result(dut, positive);
        accept(dut, negative);
        dut.req_valid = 0;
        drive(dut, positive);
        await_result(dut, negative);
        tick(dut);
        require(!dut.done && dut.req_ready,
                "An unaccepted clamp must not complete");

        // Reset suppresses both the current completion and the next offer.
        accept(dut, positive);
        drive(dut, negative);
        reset(dut);
        tick(dut);
        require(!dut.done && dut.req_ready,
                "Canceled clamps must not reappear after reset");
        check(dut, negative);
    }

    for (const Request request : {mul, div})
        for (const unsigned elapsed :
             {0u, latency(request) / 2, latency(request) - 1, latency(request)})
        {
            accept(dut, request);
            for (unsigned cycle = 0; cycle < elapsed; ++cycle)
                tick(dut);
            // The still-valid request must not be accepted on the reset edge.
            reset(dut);
            for (unsigned cycle = 0; cycle <= divide_latency; ++cycle)
            {
                require(!dut.done && dut.req_ready,
                        "Canceled request must stay canceled");
                tick(dut);
            }
            check(dut, div);
        }
}
#if TEST_PIPELINED
void pipeline(Vrisc_doom_muldiv &dut, std::string_view suite)
{
    constexpr unsigned stages = 19;
    std::array<std::optional<uint32_t>, stages> quotients;
    std::optional<uint32_t> product;
    const auto step = [&](std::optional<Request> request, bool advance = true,
                          bool flush = false, bool reset_unit = false)
    {
        const auto pins = request.value_or(Request{Remu, UINT32_MAX, 0});
        const bool divide = (pins.op & 4u) != 0;
        dut.reset = reset_unit;
        dut.divide_pipe_reset = flush;
        dut.divide_pipe_advance = advance;
        dut.divide_pipe_valid = request.has_value() && divide;
        dut.multiply_advance =
            advance && request.has_value() && !divide && !flush && !reset_unit;
        dut.multiply_op = pins.op;
        dut.multiply_lhs = pins.lhs;
        dut.multiply_rhs = pins.rhs;
        // The combined profile has no iterative request lane.
        dut.req_valid = request.has_value();
        drive(dut, pins);

        if (flush || reset_unit)
            quotients.fill(std::nullopt);
        else if (advance)
        {
            for (unsigned stage = stages - 1; stage > 0; --stage)
                quotients[stage] = quotients[stage - 1];
            quotients.front() = dut.divide_pipe_valid
                                    ? std::optional{reference(pins)}
                                    : std::nullopt;
        }
        if (dut.multiply_advance)
            product = reference(pins);

        tick(dut);
        require(!dut.req_ready && !dut.done && dut.result == 0,
                "Iterative port must stay disabled while streaming");
        require(bool(dut.divide_result_valid) == quotients.back().has_value(),
                "Divide validity must follow accepted inputs and stalls");
        if (quotients.back())
            require(dut.divide_result == *quotients.back(),
                    "Divide result must match the corresponding request");
        if (product)
            require(
                dut.multiply_result == *product,
                "Multiply result must match the most recent accepted input");
    };

    if (suite == "edges")
        edges(
            [&](Request request)
            {
                step(request);
            });
    else if (suite == "random")
        random(
            [&](Request request)
            {
                step(request);
            });
    else
    {
        const std::array<Request, 7> divisions{{
            {Div, 0x80000000, UINT32_MAX},
            {Rem, 0x80000000, 0},
            {Divu, UINT32_MAX, 1},
            {Remu, UINT32_MAX, 0x80000000},
            {FixDiv, 0x80000000, 1},
            {FixDiv, 1, 0},
            {FixDiv, -33u, -7u},
        }};
        // Fill the lane and hold the output while other inputs change.
        const auto fill = [&]
        {
            for (unsigned edge = 0; edge < 4 * stages; ++edge)
                step(divisions[edge % divisions.size()]);
        };
        fill();
        for (unsigned edge = 0; edge < stages; ++edge)
            step(divisions[edge % divisions.size()], false);
        step(Request{FixMul, 0x87654321, 0xfedcba98});
        step(Request{Mulh, 0x87654321, 0xfedcba98}, false);
        step(divisions.front(), false, true);
        for (unsigned edge = 0; edge < stages; ++edge)
            step(std::nullopt);

        fill();
        step(divisions.front(), true, false, true);
    }
    for (unsigned edge = 0; edge < stages; ++edge)
        step(std::nullopt);
}
#endif
} // namespace

int main(int argc, char **argv)
{
    if (argc != 3)
        return 2;
    VerilatedContext context;
    context.threads(1);
    Vrisc_doom_muldiv dut(&context);
#if TEST_PIPELINED
    dut.divide_pipe_reset = 0;
    dut.divide_pipe_advance = 0;
    dut.divide_pipe_valid = 0;
    dut.multiply_advance = 0;
#endif
    reset(dut);

    // Initial evaluation drives constant-one nets from their simulator
    // startup value. Start collecting toggles once the model stabilizes.
    context.coveragep()->zero();

    const std::string_view suite = argv[1];
    if (suite != "edges" && suite != "random" && suite != "protocol")
        return 2;
#if TEST_PIPELINED
    pipeline(dut, suite);
#else
    const auto check_request = [&](Request request)
    {
        check(dut, request);
    };
    if (suite == "edges")
        edges(check_request);
    else if (suite == "random")
        random(check_request);
    else
        protocol(dut);
#endif

    dut.final();
    context.coveragep()->write(argv[2]);
}
