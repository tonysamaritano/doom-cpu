#include "Vrisc_doom_muldiv.h"
#include "verilated_cov.h"

#include <array>
#include <cstdint>
#include <cstdlib>
#include <initializer_list>
#include <iostream>
#include <random>
#include <string_view>

namespace
{
enum Operation : unsigned
{
    Mul,
    Mulh,
    Mulhsu,
    Mulhu,
    Div,
    Divu,
    Rem,
    Remu,
    FixMul = 8,
    FixDiv = 12,
};

constexpr std::array<std::string_view, 8> names = {
    "MUL", "MULH", "MULHSU", "MULHU", "DIV", "DIVU", "REM", "REMU"};

struct Request
{
    Operation op;
    uint32_t lhs;
    uint32_t rhs;
};

constexpr unsigned multiply_latency = TEST_BOOTH4 ? 18 : 33;
constexpr unsigned divide_latency = 33;

int64_t signed_word(uint32_t value)
{
    if (value & 0x80000000u)
        return static_cast<int64_t>(value) - (int64_t{1} << 32);
    return value;
}

bool saturates(Request request)
{
    return (std::abs(signed_word(request.lhs)) >> 14) >=
           std::abs(signed_word(request.rhs));
}

unsigned latency(Request request)
{
    if (request.op == FixDiv && saturates(request))
        return 0;
    return request.op == FixMul || request.op < Div ? multiply_latency
                                                    : divide_latency;
}

uint32_t reference(Request request)
{
    const auto lhs = request.lhs;
    const auto rhs = request.rhs;
    const auto unsigned_product = uint64_t{lhs} * rhs;
    // Widen before using signed arithmetic so even INT32_MIN / -1 is defined.
    const auto signed_lhs = signed_word(lhs);
    const auto signed_rhs = signed_word(rhs);
    switch (request.op)
    {
    case Mul:
        return static_cast<uint32_t>(unsigned_product);
    case Mulh:
        return static_cast<uint64_t>(signed_lhs * signed_rhs) >> 32;
    case Mulhsu:
        return static_cast<uint64_t>(signed_lhs * rhs) >> 32;
    case Mulhu:
        return unsigned_product >> 32;
    case Div:
        return rhs ? static_cast<uint32_t>(signed_lhs / signed_rhs)
                   : UINT32_MAX;
    case Divu:
        return rhs ? lhs / rhs : UINT32_MAX;
    case Rem:
        return rhs ? static_cast<uint32_t>(signed_lhs % signed_rhs) : lhs;
    case Remu:
        return rhs ? lhs % rhs : lhs;
    case FixMul:
        return static_cast<uint64_t>(signed_lhs * signed_rhs) >> 16;
    case FixDiv:
        if (saturates(request))
            return (signed_lhs < 0) != (signed_rhs < 0) ? 0x80000000u
                                                        : 0x7fffffffu;
        return static_cast<uint32_t>((signed_lhs * 65536) / signed_rhs);
    }
    std::abort();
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
    const auto other_op = static_cast<Operation>(request.op ^ 7u);
    drive(dut, {other_op, ~request.lhs, ~request.rhs});
    await_result(dut, request);
    tick(dut);
    require(!dut.done && dut.req_ready, "Completion must be a single pulse");
}

void check_all(Vrisc_doom_muldiv &dut, uint32_t lhs, uint32_t rhs)
{
    for (unsigned op = 0; op < names.size(); ++op)
        check(dut, {static_cast<Operation>(op), lhs, rhs});
    if (TEST_DFIX)
    {
        check(dut, {FixMul, lhs, rhs});
        check(dut, {FixDiv, lhs, rhs});
    }
}

void edges(Vrisc_doom_muldiv &dut)
{
    constexpr std::array<uint32_t, 16> values = {
        0,          1,          2,          3,          31,         32,
        33,         0x55555555, 0x7ffffffe, 0x7fffffff, 0x80000000, 0x80000001,
        0xaaaaaaaa, 0xfffffffd, 0xfffffffe, 0xffffffff};
    for (auto lhs : values)
        for (auto rhs : values)
            check_all(dut, lhs, rhs);
    for (unsigned bit = 0; bit < 32; ++bit)
    {
        const auto one = uint32_t{1} << bit;
        check_all(dut, one, 1);
        check_all(dut, one - 1, one);
        check_all(dut, UINT32_MAX, one);
        check_all(dut, one, UINT32_MAX);
    }
}

void random(Vrisc_doom_muldiv &dut)
{
    std::mt19937 generator(0x52443332);
    for (unsigned trial = 0; trial < 2048; ++trial)
    {
        const uint32_t lhs = generator();
        const uint32_t rhs = generator();
        check_all(dut, lhs, rhs);

        // Give division operands varied magnitudes so quotients exercise all
        // bits.
        const uint32_t small_rhs = rhs >> (trial % 32);
        const uint32_t signed_rhs = (trial & 32) ? 0u - small_rhs : small_rhs;
        check(dut, {Div, lhs, signed_rhs});
        check(dut, {Divu, lhs, small_rhs});
        check(dut, {Rem, lhs, signed_rhs});
        check(dut, {Remu, lhs, small_rhs});
        if (TEST_DFIX)
        {
            check(dut, {FixDiv, lhs, signed_rhs});
            const auto guard =
                static_cast<uint32_t>(std::abs(signed_word(lhs)) >> 14);
            // Check either side of the conservative saturation boundary,
            // including quotients that fit but still must clamp.
            check(dut, {FixDiv, lhs, guard});
            check(dut, {FixDiv, lhs, 0u - guard});
            check(dut, {FixDiv, lhs, guard + 1u});
            check(dut, {FixDiv, lhs, 0u - (guard + 1u)});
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
    require(dut.req_ready && !dut.done, "Unit must be idle after reset");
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
} // namespace

int main(int argc, char **argv)
{
    if (argc != 3)
        return 2;
    VerilatedContext context;
    context.threads(1);
    Vrisc_doom_muldiv dut(&context);
    reset(dut);

    // Initial evaluation drives constant-one nets from their simulator
    // startup value. Start collecting toggles once the model stabilizes.
    context.coveragep()->zero();

    const std::string_view suite = argv[1];
    if (suite == "edges")
        edges(dut);
    else if (suite == "random")
        random(dut);
    else if (suite == "protocol")
        protocol(dut);
    else
        return 2;

    dut.final();
    context.coveragep()->write(argv[2]);
}
