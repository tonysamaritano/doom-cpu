#include "Vrisc_doom_core.h"
#include "verilated_cov.h"
#if CORE_CAPTURE_VCD
#include "verilated_vcd_c.h"
#endif
#include <cstdint>
#include <cstdlib>
#include <deque>
#include <initializer_list>
#include <iostream>
#include <optional>
#include <string_view>
#include <unordered_map>
#include <vector>

namespace
{
constexpr uint32_t io_word = 0x40000000u;
constexpr uint32_t code_word = 64;
constexpr uint32_t sram_word = 0x10000000u;
constexpr unsigned trap_vector = 0;
constexpr unsigned trap_pc = 1;
constexpr unsigned trap_cause = 2;
constexpr unsigned trap_value = 3;
constexpr unsigned interrupt_enable = 4;
constexpr uint32_t external_interrupt = 0x8000000bu;
constexpr uint32_t tret = 0x2013;
constexpr bool pipelined_multiply = TEST_UARCH_MULTIPLIER == 2;
constexpr bool pipelined_divide = TEST_UARCH_DIVIDER == 1;
constexpr unsigned divider_depth = 19;
constexpr unsigned load_use_delay = TEST_UARCH_LOAD_USE ? 0 : 1;

uint32_t immediate(unsigned opcode, unsigned op, unsigned rd, unsigned rs1,
                   int value)
{
    return ((static_cast<uint32_t>(value) & 0xfffu) << 20) | (rs1 << 15) |
           (op << 12) | (rd << 7) | opcode;
}

uint32_t split_immediate(unsigned opcode, unsigned op, unsigned rs1,
                         unsigned rs2, int value)
{
    const unsigned bits = static_cast<uint32_t>(value) & 0xfffu;
    return ((bits >> 5) << 25) | (rs2 << 20) | (rs1 << 15) | (op << 12) |
           ((bits & 31u) << 7) | opcode;
}

uint32_t addi(unsigned rd, unsigned rs1, int value)
{
    return immediate(3, 0, rd, rs1, value);
}

uint32_t add(unsigned rd, unsigned rs1, unsigned rs2)
{
    return (rs2 << 20) | (rs1 << 15) | (rd << 7) | 1u;
}

uint32_t muldiv(unsigned op, unsigned rd, unsigned lhs, unsigned rhs)
{
    return (rhs << 20) | (lhs << 15) | (op << 12) | (rd << 7) | 0x61u;
}

uint32_t doom(unsigned op, unsigned rd, unsigned lhs, unsigned rhs)
{
    return (rhs << 20) | (lhs << 15) | (op << 12) | (rd << 7) | 0x63u;
}

uint32_t lui(unsigned rd, uint32_t value)
{
    return (value & 0xfffff000u) | (rd << 7) | 5u;
}

uint32_t auipc(unsigned rd, uint32_t value)
{
    return (value & 0xfffff000u) | (rd << 7) | 7u;
}

uint32_t load(unsigned op, unsigned rd, unsigned rs1, int offset)
{
    return immediate(9, op, rd, rs1, offset);
}

uint32_t store(unsigned op, unsigned rs1, unsigned rs2, int offset)
{
    return split_immediate(11, op, rs1, rs2, offset);
}

uint32_t branch(unsigned op, unsigned rs1, unsigned rs2, int displacement)
{
    return split_immediate(13, op, rs1, rs2, displacement / 2);
}

uint32_t jal(unsigned rd, int displacement)
{
    return (static_cast<uint32_t>(displacement / 2) << 12) | (rd << 7) | 15u;
}

uint32_t jalr(unsigned rd, unsigned rs1, int offset)
{
    return immediate(17, 0, rd, rs1, offset);
}

uint32_t csrr(unsigned rd, unsigned csr)
{
    return immediate(19, 0, rd, 0, csr);
}

uint32_t csrw(unsigned csr, unsigned rs1)
{
    return immediate(19, 1, 0, rs1, csr);
}

struct Retirement
{
    uint32_t pc;
    unsigned rd = 0;
    uint32_t data = 0;
};

struct DataAccess
{
    uint32_t pc;
    bool write;
    unsigned mask;
    uint32_t data = 0;
    uint32_t address = io_word;
    bool fault = false;
};

struct BusRequest
{
    uint32_t address;
    bool write;
    unsigned mask;
    uint32_t data;
};

struct Response
{
    unsigned cycle;
    uint32_t data;
    bool fault = false;
};

class CoreTest
{
  public:
    explicit CoreTest(VerilatedContext &context) : dut(&context)
    {
    }

#if CORE_CAPTURE_VCD
    void capture(const char *path)
    {
        dut.trace(&trace, 1);
        trace.set_time_resolution("1ns");
        trace.set_time_unit("1ns");
        trace.open(path);
        expect(trace.isOpen(), "could not open VCD");
    }
#endif

    void run()
    {
        boot("hot jump loop fetches from ROM according to cache mode",
             {jal(0, 0)}, {{0}, {0}, {0}, {0}, {0}});
        finish();
        if (TEST_UARCH_ICACHE_INDEX_BITS)
            expect_value(reset_address_reads, 1,
                         "hot loop must hit after one refill");
        else
            expect(reset_address_reads >= 5,
                   "uncached hot loop must read ROM for each retirement");

        boot("adjacent register dependency and r0",
             {addi(1, 0, 7), add(2, 1, 1), addi(0, 2, 1), jalr(0, 0, 16),
              jal(0, 0)},
             {{0, 1, 7}, {4, 2, 14}, {8}, {12}, {16}, {16}});
        finish();

        arithmetic_timing();
        if (!TEST_UARCH_ICACHE_INDEX_BITS)
            enter_rewritten_code();

        // A one-cycle instruction ROM puts competing writers in EX/MEM/WB.
        fast_fetch = true;
        io_data = 0x80;
        boot("youngest producer wins, signed load feeds store",
             {lui(1, io_word), addi(2, 0, 1), addi(2, 2, 1), addi(2, 2, 1),
              add(3, 2, 2), load(0, 2, 1, 0), store(2, 1, 2, 0),
              load(2, 4, 1, 0), addi(4, 0, 9), add(5, 4, 3), jal(0, 0)},
             {{0, 1, io_word},
              {4, 2, 1},
              {8, 2, 2},
              {12, 2, 3},
              {16, 3, 6},
              {20, 2, 0xffffff80u},
              {24},
              {28, 4, 0xffffff80u},
              {32, 4, 9},
              {36, 5, 15},
              {40},
              {40}},
             {{20, false, 1}, {24, true, 15, 0xffffff80u}, {28, false, 15}});
        wait_until(
            [&]
            {
                return retired == 1;
            },
            "first forwarding retirement");
        if (!TEST_UARCH_ICACHE_INDEX_BITS && TEST_UARCH_FETCH &&
            TEST_UARCH_FORWARDING)
            for (unsigned count = 2; count <= 5; ++count)
            {
                tick();
                expect_value(retired, count,
                             "ALU dependency inserted a bubble");
            }
        wait_until(
            [&]
            {
                return !data_responses.empty();
            },
            "signed byte read accepted");
        const unsigned response_cycle = data_responses.front().cycle;
        wait_until(
            [&]
            {
                return held_data.has_value();
            },
            "dependent store offered");
        // A deferred store waits in EX. An interlocked store waits in
        // decode and takes one more edge to reach MEM.
        if (!TEST_UARCH_ICACHE_INDEX_BITS && TEST_UARCH_FETCH &&
            TEST_UARCH_FORWARDING)
            expect_value(cycle - 1,
                         response_cycle + 1 + load_use_delay +
                             !TEST_UARCH_LOAD_BYPASS + !TEST_UARCH_LSU_OFFER,
                         "load response to dependent store offer");
        expect_value(held_data->data, 0xffffff80u, "forwarded signed byte");
        finish();
        fast_fetch = false;
        fast_memory();
        pipelined_memory();
        data_access_faults();
        memory_accesses();
        redirects();

        m_extension();
        d_extension();
        trap("invalid length tag", 0xcafebabeu, 2, 0xcafebabeu);
        trap("write to a read-only CSR", csrw(trap_cause, 2), 2,
             csrw(trap_cause, 2));
        trap("TRET outside a trap", tret, 2, tret);
        trap("misaligned taken branch", branch(0, 0, 0, 2), 0, 22);
        trap("misaligned JAL leaves its link intact", jal(3, 2), 0, 22);
        trap("misaligned JALR uses the exact address", jalr(3, 3, 3), 0, 0x5d);
        trap("misaligned word load", load(2, 3, 1, 2), 4, io_word + 2);
        trap("misaligned halfword store", store(1, 1, 3, 1), 6, io_word + 1);

        successive_traps();
        misaligned_return();
        double_fault();
        resets();
        interrupts();
        if (TEST_UARCH_BRANCH_TARGET_BUFFER && !TEST_UARCH_ICACHE_INDEX_BITS)
            dynamic_predictions();
        if (TEST_UARCH_ICACHE_INDEX_BITS)
        {
            boot("upper half of the cache holds independent lines",
                 {jal(0, 1024)}, {{0}, {1024}, {0}, {1024}, {0}});
            program(1024, {jal(0, -1024)});
            finish();
            expect_value(reset_address_reads, 1, "bit ten selects another row");
            boot("different tags at one cache index", {jal(0, 2048)},
                 {{0}, {2048}, {0}, {2048}, {0}});
            program(2048, {jal(0, -2048)});
            finish();
            expect(reset_address_reads >= 3,
                   "conflicting tag must cause refill");
        }
        dut.final();
    }

  private:
    static constexpr unsigned wait_limit = 1024;

    void interrupts()
    {
        irq_external = true;
        boot("interrupt mask, level retrigger on TRET, then resume",
             {lui(1, io_word), csrr(5, interrupt_enable), addi(2, 0, -2),
              csrw(interrupt_enable, 2), csrr(5, interrupt_enable),
              addi(2, 0, -1), csrw(interrupt_enable, 2), store(2, 1, 2, 0),
              csrr(5, interrupt_enable), jal(0, 0)},
             {{0, 1, io_word},
              {4, 5, 0},
              {8, 2, 0xfffffffeu},
              {12},
              {16, 5, 0},
              {20, 2, 0xffffffffu},
              {24},
              {0x100, 6, 28},
              {0x104, 7, external_interrupt},
              {0x108, 8, 0},
              {0x10c, 9, 1},
              {0x110},
              {0x100, 6, 28},
              {0x104, 7, external_interrupt},
              {0x108, 8, 0},
              {0x10c, 9, 1},
              {0x110},
              {28},
              {32, 5, 1},
              {36},
              {36}},
             {{28, true, 15, 0xffffffffu}});
        program(0x100, {csrr(6, trap_pc), csrr(7, trap_cause),
                        csrr(8, trap_value), csrr(9, interrupt_enable), tret});
        wait_for_retirements(13);
        irq_external = false;
        finish();

        irq_external = true;
        boot("reset masks an asserted interrupt after it was enabled",
             {csrr(5, interrupt_enable), jal(0, 0)}, {{0, 5, 0}, {4}, {4}});
        finish();
        irq_external = false;

        fast_fetch = true;
        boot("retiring CSR disable masks a simultaneous interrupt",
             {addi(2, 0, 1), csrw(interrupt_enable, 2),
              csrw(interrupt_enable, 0), csrr(5, interrupt_enable), jal(0, 0)},
             {{0, 2, 1}, {4}, {8}, {12, 5, 0}, {16}, {16}});
        wait_for_wb(8);
        irq_external = true;
        finish();
        irq_external = false;

        for (const bool ready_bus : {false, true})
        {
            fast_data = ready_bus;
            for (const bool link : {false, true})
            {
                boot(
                    link
                        ? "interrupt preserves a retiring JAL link"
                        : "interrupt resumes at a retiring taken branch target",
                    {lui(1, io_word), addi(2, 0, 1), csrw(interrupt_enable, 2),
                     link ? jal(4, 12) : branch(0, 0, 0, 12), store(2, 1, 0, 0),
                     0, store(2, 1, 2, 0), jal(0, 0)},
                    {{0, 1, io_word},
                     {4, 2, 1},
                     {8},
                     link ? Retirement{12, 4, 16} : Retirement{12},
                     {0x100, 6, 24},
                     {0x104},
                     {24},
                     {28},
                     {28}},
                    {{24, true, 15, 1}});
                program(0x100, {csrr(6, trap_pc), tret});
                wait_for_wb(12);
                irq_external = true;
                tick();
                irq_external = false;
                finish();
            }
        }
        fast_data = false;

        interrupt_fetch();
        if (!TEST_UARCH_ICACHE_INDEX_BITS && TEST_UARCH_FETCH &&
            TEST_UARCH_FORWARDING && TEST_UARCH_BRANCH_PREDICT &&
            TEST_UARCH_REDIRECT_OFFER)
            interrupt_prediction();
        interrupt_memory();
        interrupt_muldiv();

        constexpr uint32_t invalid = 0xcafebabeu;
        boot("synchronous WB fault wins over external interrupt",
             {lui(1, io_word), addi(2, 0, 1), csrw(interrupt_enable, 2),
              load(2, 3, 1, 0), invalid},
             {{0, 1, io_word},
              {4, 2, 1},
              {8},
              {12, 3, 42},
              {0x100, 6, 16},
              {0x104, 7, 2},
              {0x108, 8, invalid},
              {0x10c},
              {0x10c}},
             {{12, false, 15}});
        program(0x100, {csrr(6, trap_pc), csrr(7, trap_cause),
                        csrr(8, trap_value), jal(0, 0)});
        // The older load stalls MEM long enough for the faulting word to
        // wait in EX. When the load retires, the next WB packet is the fault.
        wait_for_retirements(4);
        expect_value(dut.retire_pc, 16, "faulting WB PC after the load");
        irq_external = true;
        finish();
        irq_external = false;
        fast_fetch = false;
    }

    void interrupt_fetch()
    {
        constexpr uint32_t target = 0x80;
        boot("interrupt drains the held branch target before handler fetch",
             {addi(2, 0, 1), csrw(interrupt_enable, 2), jal(0, target - 8)},
             {{0, 2, 1},
              {4},
              {8},
              {0x100, 6, target},
              {0x104, 7, external_interrupt},
              {0x108},
              {target, 3, 99},
              {target + 4},
              {target + 4}});
        program(target, {addi(3, 0, 99), jal(0, 0)});
        program(0x100, {csrr(6, trap_pc), csrr(7, trap_cause), tret});
        blocked_instruction = target;
        wait_until(
            [this, target]
            {
                return retired == 3 && held_instruction == target;
            },
            "waiting for the retired branch and stalled target");
        irq_external = true;
        tick();
        irq_external = false;
        expect_value(retired, 3,
                     "retirements while the target remains stalled");
        expect(held_instruction == target, "interrupt lost the old bus offer");
        blocked_instruction.reset();
        finish();
    }

    void interrupt_prediction()
    {
        constexpr uint32_t target = 16;
        boot("interrupt discards a held fetch from a younger prediction",
             {lui(1, io_word), addi(2, 0, 1), csrw(interrupt_enable, 2),
              jal(0, 12), store(2, 1, 0, 0), jal(0, 0), addi(3, 0, 9),
              addi(5, 3, 1), branch(1, 0, 0, -16), store(2, 1, 5, 0),
              jal(0, 0)},
             {{0, 1, io_word},
              {4, 2, 1},
              {8},
              {12},
              {24, 3, 9},
              {0x100, 6, 28},
              {0x104, 7, external_interrupt},
              {0x108},
              {28, 5, 10},
              {32},
              {36},
              {40},
              {40}},
             {{36, true, 15, 10}});
        program(0x100, {csrr(6, trap_pc), csrr(7, trap_cause), tret});
        wait_for_wb(24);
        // PC 32 is predicting PC 16 from EX while the IRQ flushes WB.
        blocked_instruction = target;
        irq_external = true;
        tick();
        irq_external = false;
        expect(held_instruction == target,
               "prediction did not offer its target");
        tick();
        expect(held_instruction == target,
               "handler redirect lost the held offer");
        expect_value(retired, 5, "retirements while the stale fetch is held");
        blocked_instruction.reset();
        finish();
    }

    void interrupt_memory()
    {
        boot("interrupt lets a stalled store complete exactly once",
             {lui(1, io_word), addi(2, 0, 1), csrw(interrupt_enable, 2),
              store(2, 1, 2, 0), store(2, 1, 0, 0), jal(0, 0)},
             {{0, 1, io_word},
              {4, 2, 1},
              {8},
              {12},
              {0x100, 6, 16},
              {0x104, 7, external_interrupt},
              {0x108},
              {16},
              {20},
              {20}},
             {{12, true, 15, 1}, {16, true, 15, 0}});
        program(0x100, {csrr(6, trap_pc), csrr(7, trap_cause), tret});
        wait_until(
            [this]
            {
                return held_data.has_value();
            },
            "waiting for a stalled store offer");
        irq_external = true;
        wait_for_retirements(5);
        irq_external = false;
        finish();

        io_data = 42;
        boot("short interrupt pulse ends before load retirement",
             {lui(1, io_word), addi(2, 0, 1), csrw(interrupt_enable, 2),
              load(2, 3, 1, 0), add(4, 3, 3), jal(0, 0)},
             {{0, 1, io_word},
              {4, 2, 1},
              {8},
              {12, 3, 42},
              {16, 4, 84},
              {20},
              {20}},
             {{12, false, 15}});
        wait_until(
            [this]
            {
                return !data_responses.empty();
            },
            "waiting for a load response in flight");
        irq_external = true;
        tick();
        irq_external = false;
        finish();
    }

    void interrupt_muldiv()
    {
        if (!TEST_MULDIV)
            return;

        if (pipelined_divide)
        {
            fast_fetch = true;
            boot("interrupt restarts an unretired array divide",
                 {lui(3, 0x60000000), addi(4, 0, 3), csrw(interrupt_enable, 4),
                  muldiv(4, 5, 3, 4), add(6, 5, 5), jal(0, 0)},
                 {{0, 3, 0x60000000},
                  {4, 4, 3},
                  {8},
                  {0x100, 7, 12},
                  {0x104},
                  {12, 5, 0x20000000},
                  {16, 6, 0x40000000},
                  {20}});
            program(0x100, {csrr(7, trap_pc), tret});
            wait_for_retirements(3);
            irq_external = true;
            wait_for_retirements(4);
            irq_external = false;
            finish();
            fast_fetch = false;
            return;
        }

        boot(
            "interrupt retires an in-flight divide before entering the handler",
            {lui(3, 0x60000000), addi(4, 0, 3), csrw(interrupt_enable, 4),
             muldiv(4, 5, 3, 4), add(6, 5, 5), jal(0, 0)},
            {{0, 3, 0x60000000},
             {4, 4, 3},
             {8},
             {12, 5, 0x20000000},
             {0x100, 7, 16},
             {0x104, 8, 0x20000000},
             {0x108},
             {16, 6, 0x40000000},
             {20},
             {20}});
        program(0x100, {csrr(7, trap_pc), addi(8, 5, 0), tret});
        wait_for_retirements(3);
        for (unsigned i = 0; i < 12; ++i)
            tick();
        expect_value(retired, 3, "retirements before the interrupt");
        irq_external = true;
        wait_for_retirements(5);
        irq_external = false;
        finish();
        fast_fetch = false;
    }

    void wait_for_retirements(unsigned count)
    {
        wait_until(
            [this, count]
            {
                return retired == count;
            },
            "waiting for the retirement count");
    }

    void wait_for_wb(uint32_t pc)
    {
        wait_until(
            [this, pc]
            {
                return dut.retire_valid && dut.retire_pc == pc;
            },
            "waiting for a specific WB PC");
    }

    void m_extension()
    {
        // Use the same raw words on both builds; catch accidental field
        // aliases.
        constexpr uint32_t results[] = {21, 0, 0xfffffff9u, 0xfffffff6u,
                                        2,  0, 0xffffffffu, 0xfffffff9u};
        fast_fetch = true;
        for (unsigned op = 0; op < 8; ++op)
        {
            const uint32_t word = muldiv(op, 3, 3, 4);
            if (TEST_MULDIV)
            {
                boot("M instruction with an overlapping destination",
                     {addi(3, 0, -7), addi(4, 0, -3), word, add(5, 3, 3),
                      jal(0, 0)},
                     {{0, 3, 0xfffffff9u},
                      {4, 4, 0xfffffffdu},
                      {8, 3, results[op]},
                      {12, 5, results[op] * 2u},
                      {16},
                      {16}});
                finish();
            }
            else
                trap("disabled M operation", word, 2, word);

            // Each fixed upper bit, length tag, and unclaimed family bit must
            // participate in the decode. Families below 48 include base ops.
            for (unsigned bit = 25; bit < 32; ++bit)
                trap("reserved M upper function", word | (1u << bit), 2,
                     word | (1u << bit));
            trap("invalid M length", word - 1, 2, word - 1);
            for (unsigned family = 50; family <= 63; ++family)
            {
                const uint32_t other = (word & ~0x7fu) | (family << 1) | 1u;
                trap("unclaimed extension family", other, 2, other);
            }
        }

        if (TEST_MULDIV)
        {
            const auto arithmetic_interval =
                [this](unsigned op, uint32_t result, unsigned lhs = 24)
            {
                const auto load_dividend =
                    lhs < 2048 ? addi(3, 0, lhs) : lui(3, lhs);
                boot("arithmetic retirement interval",
                     {load_dividend, addi(4, 0, 3), muldiv(op, 5, 3, 4),
                      jal(0, 0)},
                     {{0, 3, lhs}, {4, 4, 3}, {8, 5, result}, {12}});
                finish();
                return retire_cycles[2] - retire_cycles[1];
            };
            const unsigned divide_interval =
                arithmetic_interval(4, 0x20000000, 0x60000000);
            const unsigned multiply_interval = arithmetic_interval(0, 72);
            constexpr int divide_latency =
                pipelined_divide ? divider_depth - 1 : 33;
            // A request costs one launch clock before the unit's latency.
            constexpr int multiply_latencies[] = {33, 18, -1};
            expect_value(divide_interval,
                         static_cast<int>(multiply_interval) + divide_latency -
                             multiply_latencies[TEST_UARCH_MULTIPLIER],
                         "relative multiply and divide retirement intervals");
            expect_value(arithmetic_interval(4, 8), divide_interval,
                         "divide latency with a narrow dividend");
            expect_value(arithmetic_interval(4, 0, 2), divide_interval,
                         "divide latency with a zero quotient");

            boot("independent multiplies followed by a dependent multiply",
                 {addi(3, 0, -7), addi(4, 0, -3), muldiv(0, 5, 3, 4),
                  muldiv(3, 6, 3, 4), muldiv(0, 7, 6, 5), jal(0, 0)},
                 {{0, 3, 0xfffffff9u},
                  {4, 4, 0xfffffffdu},
                  {8, 5, 21},
                  {12, 6, 0xfffffff6u},
                  {16, 7, 0xffffff2eu},
                  {20}});
            finish();
            if (pipelined_multiply && TEST_UARCH_FETCH &&
                TEST_UARCH_FORWARDING && !TEST_UARCH_ICACHE_INDEX_BITS)
            {
                expect_value(
                    retire_cycles[3] - retire_cycles[2], 1,
                    "independent array multiplies retire back-to-back");
                expect_value(
                    retire_cycles[4] - retire_cycles[3], 2,
                    "dependent array multiplication forwards its result");
            }

            if (pipelined_divide)
            {
                array_divide_timing();
                deep_divide_stream();
            }
            if (TEST_UARCH_DATA_OUTSTANDING == 2)
            {
                if (pipelined_multiply)
                    array_arithmetic_backpressure(false);
                if (pipelined_divide)
                    array_arithmetic_backpressure(true);
            }

            io_data = 35;
            boot("load to divide to multiply to store, flush wrong-path divide",
                 {lui(1, io_word), addi(2, 0, 5), load(2, 3, 1, 0),
                  muldiv(5, 3, 3, 2), muldiv(0, 4, 3, 3), store(2, 1, 4, 0),
                  muldiv(7, 0, 4, 2), branch(0, 0, 0, 12), muldiv(4, 3, 1, 2),
                  store(2, 1, 2, 0), muldiv(6, 5, 4, 2), jal(0, 0)},
                 {{0, 1, io_word},
                  {4, 2, 5},
                  {8, 3, 35},
                  {12, 3, 7},
                  {16, 4, 49},
                  {20},
                  {24},
                  {28},
                  {40, 5, 4},
                  {44},
                  {44}},
                 {{8, false, 15}, {20, true, 15, 49}});
            finish();

            boot("older load fault squashes multiply and dependent store",
                 {addi(5, 0, 99), load(2, 4, 0, 2), muldiv(0, 5, 5, 5),
                  store(2, 0, 5, 0)},
                 {{0, 5, 99},
                  {0x100, 6, 4},
                  {0x104, 7, 4},
                  {0x108, 8, 99},
                  {0x10c},
                  {0x10c}});
            program(0x100, {csrr(6, trap_pc), csrr(7, trap_cause),
                            addi(8, 5, 0), jal(0, 0)});
            finish();

            boot("reset while a divide is busy",
                 {addi(3, 0, 97), addi(4, 0, 3), muldiv(4, 5, 3, 4), jal(0, 0)},
                 {{0, 3, 97}, {4, 4, 3}, {8, 5, 32}, {12}});
            wait_for_retirements(2);
            for (unsigned i = 0; i < 4; ++i)
                tick();
            boot("first multiply after reset",
                 {addi(3, 0, 11), muldiv(0, 5, 3, 3), jal(0, 0)},
                 {{0, 3, 11}, {4, 5, 121}, {8}, {8}});
            finish();
        }
        fast_fetch = false;
    }

    void array_divide_timing()
    {
        boot("array division and remainder forward through mixed arithmetic",
             {addi(2, 0, 84), addi(3, 0, 5), addi(4, 0, 2), muldiv(4, 5, 2, 3),
              muldiv(7, 6, 2, 3), muldiv(4, 7, 6, 4), muldiv(0, 8, 3, 3),
              muldiv(5, 9, 8, 3), jal(0, 0)},
             {{0, 2, 84},
              {4, 3, 5},
              {8, 4, 2},
              {12, 5, 16},
              {16, 6, 4},
              {20, 7, 2},
              {24, 8, 25},
              {28, 9, 5},
              {32}});
        finish();
        if (TEST_UARCH_FETCH && TEST_UARCH_FORWARDING &&
            !TEST_UARCH_ICACHE_INDEX_BITS)
        {
            expect_value(retire_cycles[4] - retire_cycles[3], 1,
                         "independent array divides retire back-to-back");
            expect_value(retire_cycles[5] - retire_cycles[4], divider_depth + 2,
                         "dependent array divide forwards its result");
        }

        boot("older bus fault squashes array divide and its dependent store",
             {lui(1, io_word), addi(4, 0, 63), addi(5, 0, 7), load(2, 3, 1, 0),
              muldiv(4, 4, 4, 5), store(2, 1, 4, 0)},
             {{0, 1, io_word}, {4, 4, 63}, {8, 5, 7}, {0x100, 6, 63}, {0x104}},
             {{12, false, 15, 0, io_word, true}});
        program(0x100, {addi(6, 4, 0), jal(0, 0)});
        finish();
    }

    void deep_divide_stream()
    {
        constexpr unsigned length = 2 * divider_depth + 5;
        constexpr unsigned results[] = {16, 12, 4, 0};
        boot("independent divide burst exceeds the pipeline depth",
             {addi(2, 0, 84), addi(3, 0, 5), addi(4, 0, 7)},
             {{0, 2, 84}, {4, 3, 5}, {8, 4, 7}});
        for (unsigned i = 0; i < length; ++i)
        {
            const uint32_t pc = 12 + 4 * i;
            const unsigned rd = 5 + i % 16;
            const unsigned op = 4 + i % 4;
            program(pc, {muldiv(op, rd, 2, 3 + i % 2)});
            retirements.push_back({pc, rd, results[i % 4]});
        }
        const uint32_t pc = 12 + 4 * length;
        const unsigned rd = 5 + (length - 1) % 16;
        program(pc, {add(25, rd, 3), jal(0, 0)});
        retirements.push_back({pc, 25, results[(length - 1) % 4] + 5});
        retirements.push_back({pc + 4});
        finish();
        if (TEST_UARCH_FETCH && TEST_UARCH_FORWARDING &&
            !TEST_UARCH_ICACHE_INDEX_BITS)
            for (unsigned i = 1; i < length; ++i)
                expect_value(
                    retire_cycles[i + 3] - retire_cycles[i + 2], 1,
                    "deep divider sustains one independent result per clock");
    }

    void array_arithmetic_backpressure(bool divide)
    {
        fast_data = true;
        ram_data = 31;
        const unsigned first_op = divide ? 4 : 0;
        const unsigned second_op = divide ? 7 : 0;
        const unsigned first_result = divide ? 7 : 847;
        const unsigned second_result = divide ? 11 : 121;
        const auto hold_result = [&](std::string_view name)
        {
            block_data_response = true;
            boot(
                name,
                {lui(1, sram_word), addi(2, 0, 77), addi(3, 0, 11),
                 load(2, 4, 1, 0), load(2, 5, 1, 0), muldiv(first_op, 6, 2, 3),
                 muldiv(second_op, 7, 3, second_op == 0 ? 3 : 2), jal(0, 0)},
                {{0, 1, sram_word},
                 {4, 2, 77},
                 {8, 3, 11},
                 {12, 4, 31},
                 {16, 5, 31},
                 {20, 6, first_result},
                 {24, 7, second_result},
                 {28}},
                {{12, false, 15, 0, sram_word}, {16, false, 15, 0, sram_word}});
            wait_until(
                [this]
                {
                    return accepted_data == 2;
                },
                "the two older loads fill the retirement queue");
            // Allow arithmetic to reach its output with older loads queued.
            const unsigned hold_clocks = divide ? divider_depth + 4 : 12;
            for (unsigned i = 0; i < hold_clocks; ++i)
                tick();
            expect_value(completed_data, 0, "older load responses held");
            expect_value(retired, 3, "retirement waits for older loads");
        };

        hold_result("array arithmetic holds its result under backpressure");
        block_data_response = false;
        finish();

        hold_result("reset with an arithmetic result held before retirement");
        boot("reset cancels held arithmetic and both load responses",
             {addi(2, 0, 9), addi(3, 0, 3), muldiv(first_op, 6, 2, 3),
              jal(0, 0)},
             {{0, 2, 9}, {4, 3, 3}, {8, 6, divide ? 3u : 27u}, {12}});
        block_data_response = false;
        finish();
        fast_data = false;
    }

    void d_extension()
    {
        constexpr bool enabled[] = {TEST_DFIX, TEST_DFIX, TEST_DSPOT,
                                    TEST_DLBUX};
        for (unsigned op = 0; op < 8; ++op)
        {
            const uint32_t word = doom(op, 3, 1, op == 2 ? 0 : 3);
            if (op >= 4 || !enabled[op])
                trap("disabled or reserved D operation", word, 2, word);
            for (unsigned bit = 25; bit < 32; ++bit)
                trap("reserved D upper function", word | (1u << bit), 2,
                     word | (1u << bit));
            trap("invalid D length", word - 1, 2, word - 1);
        }
        const uint32_t bad_spot = doom(2, 3, 1, 1);
        trap("D spot requires rs2 to be zero", bad_spot, 2, bad_spot);

        if (TEST_DFIX)
        {
            fast_fetch = true;
            boot("fixed-point operations share operands and bypass results",
                 {lui(3, 0xfffe8000), lui(4, 0x18000), doom(0, 3, 3, 4),
                  doom(1, 4, 3, 4), add(5, 4, 4), doom(0, 0, 3, 4),
                  doom(1, 6, 0, 0), doom(1, 7, 3, 4), jal(0, 0)},
                 {{0, 3, 0xfffe8000u},
                  {4, 4, 0x18000},
                  {8, 3, 0xfffdc000u},
                  {12, 4, 0xfffe8000u},
                  {16, 5, 0xfffd0000u},
                  {20},
                  {24, 6, 0x7fffffffu},
                  {28, 7, 0x18000},
                  {32},
                  {32}});
            finish();
            interrupt_fixdiv();
            fast_fetch = false;
        }

        if (TEST_DSPOT)
        {
            fast_fetch = true;
            boot("spot selects two fields in row-major order and forwards",
                 {lui(3, 0xa800d000), addi(3, 3, 0x400), doom(2, 3, 3, 0),
                  addi(4, 3, 1), doom(2, 0, 3, 0), jal(0, 0)},
                 {{0, 3, 0xa800d000u},
                  {4, 3, 0xa800d400u},
                  {8, 3, 0xd6a},
                  {12, 4, 0xd6b},
                  {16},
                  {20},
                  {20}});
            finish();
            fast_fetch = false;
        }

        if (TEST_DLBUX)
            indexed_byte_loads();
    }

    void interrupt_fixdiv()
    {
        // A pending IRQ takes effect as CSRW retires. The younger -3/0
        // would saturate to INT_MIN. Change its divisor before restarting
        // it, and put the opposite saturation (0/0) just beyond TRET.
        irq_external = true;
        boot("IRQ and TRET squash saturating divides before a visible retry",
             {lui(1, io_word), addi(3, 0, -3), addi(4, 0, 0), addi(5, 0, 99),
              addi(2, 0, 1), csrw(interrupt_enable, 2), doom(1, 5, 3, 4),
              store(2, 1, 5, 0), jal(0, 0)},
             {{0, 1, io_word},
              {4, 3, 0xfffffffdu},
              {8, 4, 0},
              {12, 5, 99},
              {16, 2, 1},
              {20},
              {0x100, 6, 24},
              {0x104, 7, external_interrupt},
              {0x108, 8, 99},
              {0x10c, 4, 2},
              {0x110},
              {24, 5, 0xfffe8000u},
              {28},
              {32},
              {32}},
             {{28, true, 15, 0xfffe8000u}});
        program(0x100, {csrr(6, trap_pc), csrr(7, trap_cause), addi(8, 5, 0),
                        addi(4, 0, 2), tret, doom(1, 5, 0, 0)});
        wait_for_retirements(7);
        irq_external = false;
        finish();
    }

    void indexed_byte_loads()
    {
        io_data = 0xa0785634u;
        fast_fetch = true;
        boot("indexed byte lanes, wrapped address, aliases, and r0 MMIO",
             {addi(1, 0, -1), lui(2, io_word), addi(2, 2, 1), doom(3, 2, 1, 2),
              lui(3, io_word), addi(4, 0, 1), doom(3, 4, 3, 4), addi(4, 0, 2),
              doom(3, 0, 3, 4), addi(4, 4, 1), doom(3, 3, 3, 4), add(5, 3, 3),
              jal(0, 0)},
             {{0, 1, 0xffffffffu},
              {4, 2, io_word},
              {8, 2, io_word + 1},
              {12, 2, 0x34},
              {16, 3, io_word},
              {20, 4, 1},
              {24, 4, 0x56},
              {28, 4, 2},
              {32},
              {36, 4, 3},
              {40, 3, 0xa0},
              {44, 5, 0x140},
              {48},
              {48}},
             {{12, false, 1}, {24, false, 2}, {32, false, 4}, {40, false, 8}});
        finish();

        boot("older illegal instruction suppresses indexed MMIO load",
             {lui(1, io_word), 0, doom(3, 0, 1, 0)},
             {{0, 1, io_word}, {0x100, 3, 4}, {0x104, 4, 2}, {0x108}, {0x108}});
        program(0x100, {csrr(3, trap_pc), csrr(4, trap_cause), jal(0, 0)});
        finish();

        boot("interrupt waits for the indexed MMIO read to r0",
             {lui(1, io_word), addi(2, 0, 1), csrw(interrupt_enable, 2),
              doom(3, 0, 1, 2), jal(0, 0)},
             {{0, 1, io_word},
              {4, 2, 1},
              {8},
              {12},
              {0x100, 3, 16},
              {0x104},
              {16},
              {16}},
             {{12, false, 2}});
        program(0x100, {csrr(3, trap_pc), tret});
        wait_until(
            [this]
            {
                return held_data.has_value();
            },
            "waiting for the indexed load offer");
        irq_external = true;
        wait_for_retirements(5);
        irq_external = false;
        finish();
        fast_fetch = false;
    }

    void arithmetic_timing()
    {
        if (TEST_UARCH_ICACHE_INDEX_BITS)
            return;
        fast_fetch = true;
        boot("independent ALU pair retirement window",
             {addi(1, 0, 1), addi(2, 0, 2), addi(3, 0, 3), jal(0, 0)},
             {{0, 1, 1}, {4, 2, 2}, {8, 3, 3}});
        finish();
        // Match the two-instruction window in docs/learning.md. The first
        // ALU instruction warms the pipeline and marks the window start.
        const unsigned spacing = TEST_UARCH_FETCH ? 1 : 4;
        expect_value(retire_cycles[1] - retire_cycles[0], spacing,
                     "first independent ALU retirement interval");
        expect_value(retire_cycles[2] - retire_cycles[1], spacing,
                     "second independent ALU retirement interval");
        expect_value(retire_cycles[2] - retire_cycles[0], 2 * spacing,
                     "independent ALU pair retirement window");

        boot("dependent ALU retires after its producer",
             {addi(1, 0, 2), addi(2, 1, 7), jal(0, 0)}, {{0, 1, 2}, {4, 2, 9}});
        finish();
        if (TEST_UARCH_FETCH)
            expect_value(retire_cycles[1] - retire_cycles[0],
                         TEST_UARCH_FORWARDING ? 1 : 4,
                         "dependent ALU retirement interval");
        fast_fetch = false;
    }

    void fast_memory()
    {
        fast_fetch = true;
        fast_data = true;
        io_data = 0x80;
        boot("ready bus, next-cycle responses, and load-to-store forwarding",
             {lui(1, io_word), load(0, 2, 1, 0), store(2, 1, 2, 0), jal(0, 0)},
             {{0, 1, io_word}, {4, 2, 0xffffff80u}, {8}, {12}, {12}},
             {{4, false, 1}, {8, true, 15, 0xffffff80u}});
        wait_for_retirements(1);
        if (!TEST_UARCH_ICACHE_INDEX_BITS && TEST_UARCH_FETCH &&
            TEST_UARCH_FORWARDING)
            expect(data_responses.empty() != TEST_UARCH_LSU_OFFER,
                   "LSU offer timing at the preceding instruction retirement");
        for (unsigned count : {2u, 3u})
        {
            wait_until(
                [this]
                {
                    return !data_responses.empty();
                },
                "waiting for the accepted access");
            expect_value(data_responses.front().cycle, cycle,
                         "next-cycle response");
            tick();
            expect_value(retired, count - 1, "retirements on response edge");
            if (!TEST_UARCH_LOAD_BYPASS)
            {
                tick();
                expect_value(retired, count - 1,
                             "retirement with a registered completion");
            }
            tick();
            expect_value(retired, count, "LSU completion to retirement timing");
        }
        finish();
        fast_data = false;
        fast_fetch = false;
    }

    void pipelined_memory()
    {
        fast_fetch = true;
        fast_data = true;
        const auto byte_load = [](unsigned rd, unsigned offset_reg, int offset)
        {
            return TEST_DLBUX ? doom(3, rd, 1, offset_reg)
                              : load(3, rd, 1, offset);
        };
        ram_data = 0x807f5634u;
        boot("consecutive byte loads and byte stores on one-cycle SRAM",
             {lui(1, sram_word), addi(2, 0, 1), addi(3, 0, 2),
              byte_load(4, 2, 1), byte_load(5, 3, 2), store(0, 1, 2, 1),
              store(0, 1, 3, 2), load(2, 6, 1, 0), store(0, 1, 6, 0),
              add(7, 6, 6), jal(0, 0)},
             {{0, 1, sram_word},
              {4, 2, 1},
              {8, 3, 2},
              {12, 4, 0x56},
              {16, 5, 0x7f},
              {20},
              {24},
              {28, 6, 0x80020134u},
              {32},
              {36, 7, 0x00040268u},
              {40},
              {40}},
             {{12, false, 2, 0, sram_word},
              {16, false, 4, 0, sram_word},
              {20, true, 2, 0x00000100u, sram_word},
              {24, true, 4, 0x00020000u, sram_word},
              {28, false, 15, 0, sram_word},
              {32, true, 1, 0x34, sram_word}});
        finish();
        if (!TEST_UARCH_ICACHE_INDEX_BITS && TEST_UARCH_FETCH &&
            TEST_UARCH_FORWARDING && TEST_UARCH_LOAD_BYPASS &&
            TEST_UARCH_LSU_OFFER)
        {
            const unsigned spacing = TEST_UARCH_DATA_OUTSTANDING == 1 ? 2 : 1;
            for (unsigned index = 1; index < 5; ++index)
                expect_value(data_accept_cycles[index],
                             data_accept_cycles[0] + index * spacing,
                             "cycle of consecutive SRAM request");
            for (unsigned index = 4; index <= 7; ++index)
                expect_value(retire_cycles[index],
                             retire_cycles[3] + (index - 3) * spacing,
                             "cycle of consecutive SRAM retirement");
            expect_value(data_accept_cycles[5],
                         data_accept_cycles[4] + 2 + load_use_delay,
                         "cycle of dependent store request");
            expect_value(retire_cycles[8],
                         retire_cycles[7] + 2 + load_use_delay,
                         "cycle of dependent store retirement");
        }

        block_data_response = true;
        boot("reset cancels outstanding SRAM replies, preserving store "
             "bytes",
             {lui(1, sram_word), addi(2, 0, 0x45), store(0, 1, 2, 0),
              load(2, 3, 1, 0), store(0, 1, 2, 1), jal(0, 0)},
             {{0, 1, sram_word}, {4, 2, 0x45}},
             {{8, true, 1, 0x45, sram_word}, {12, false, 15, 0, sram_word}});
        wait_until(
            [this]
            {
                return data_responses.size() == TEST_UARCH_DATA_OUTSTANDING;
            },
            "waiting for all SRAM credits to be used");
        for (unsigned i = 0; i < 8; ++i)
            tick();
        expect_value(data_responses.size(), TEST_UARCH_DATA_OUTSTANDING,
                     "used credits while blocked");
        expect_value(ram_data, 0x80020145u, "accepted store side effect");
        block_data_response = false;
        boot("reset returns all credits without stale load writeback",
             {lui(1, sram_word), load(2, 3, 1, 0), load(3, 4, 1, 1), jal(0, 0)},
             {{0, 1, sram_word}, {4, 3, 0x80020145u}, {8, 4, 1}, {12}, {12}},
             {{4, false, 15, 0, sram_word}, {8, false, 2, 0, sram_word}});
        finish();

        block_data_response = true;
        boot("interrupt drains outstanding SRAM accesses before younger MMIO",
             {lui(1, sram_word), lui(2, io_word), addi(3, 0, 1),
              csrw(interrupt_enable, 3), store(0, 1, 3, 2), load(2, 4, 1, 0),
              store(2, 2, 3, 0), jal(0, 0)},
             {{0, 1, sram_word},
              {4, 2, io_word},
              {8, 3, 1},
              {12},
              {16},
              {20, 4, 0x80010145u},
              {0x100, 5, 24},
              {0x104, 6, external_interrupt},
              {0x108},
              {24},
              {28},
              {28}},
             {{16, true, 4, 0x00010000u, sram_word},
              {20, false, 15, 0, sram_word},
              {24, true, 15, 1}});
        program(0x100, {csrr(5, trap_pc), csrr(6, trap_cause), tret});
        wait_until(
            [this]
            {
                return data_responses.size() == TEST_UARCH_DATA_OUTSTANDING;
            },
            "waiting for outstanding accesses before IRQ");
        if (TEST_UARCH_DATA_OUTSTANDING == 1)
        {
            block_data_response = false;
            wait_until(
                [this]
                {
                    return accepted_data == 2;
                },
                "waiting for the second access to use the returned credit");
        }
        irq_external = true;
        block_data_response = false;
        wait_for_retirements(8);
        expect_value(accepted_data, 2,
                     "younger MMIO accepted before IRQ entry");
        irq_external = false;
        finish();

        block_data_response = true;
        boot(
            "stalled backward branch predicts once and squashes a younger load",
            {lui(1, sram_word), load(2, 0, 1, 0), load(2, 0, 1, 0),
             load(2, 0, 1, 0), branch(1, 0, 0, -4), jal(0, 0)},
            {{0, 1, sram_word}, {4}, {8}, {12}, {16}, {20}, {20}},
            {{4, false, 15, 0, sram_word},
             {8, false, 15, 0, sram_word},
             {12, false, 15, 0, sram_word}});
        wait_until(
            [this]
            {
                return data_responses.size() == TEST_UARCH_DATA_OUTSTANDING;
            },
            "waiting for the blocked load queue to fill");
        for (unsigned i = 0; i < 32; ++i)
            tick();
        block_data_response = false;
        finish();

        block_data_response = true;
        boot("a backward branch waits for a load operand",
             {lui(1, sram_word), load(2, 2, 1, 0), branch(1, 2, 2, -4),
              jal(0, 0)},
             {{0, 1, sram_word}, {4, 2, ram_data}, {8}, {12}, {12}},
             {{4, false, 15, 0, sram_word}});
        wait_until(
            [this]
            {
                return !data_responses.empty();
            },
            "waiting for the branch operand load");
        for (unsigned i = 0; i < 16; ++i)
            tick();
        block_data_response = false;
        finish();

        block_data_response = true;
        const unsigned queued_writer = TEST_UARCH_DATA_OUTSTANDING == 1 ? 2 : 3;
        boot("dependent arithmetic waits for a queued load",
             {lui(1, sram_word), load(2, 2, 1, 0), load(2, 3, 1, 0),
              addi(4, queued_writer, 1), jal(0, 0)},
             {{0, 1, sram_word},
              {4, 2, ram_data},
              {8, 3, ram_data},
              {12, 4, ram_data + 1},
              {16},
              {16}},
             {{4, false, 15, 0, sram_word}, {8, false, 15, 0, sram_word}});
        wait_until(
            [this]
            {
                return data_responses.size() == TEST_UARCH_DATA_OUTSTANDING;
            },
            "waiting for a queued destination register");
        for (unsigned i = 0; i < 24; ++i)
            tick();
        expect_value(retired, 1, "retirement before queued load response");
        block_data_response = false;
        finish();

        block_data_response = true;
        boot("dependent arithmetic waits for a queued CSR read behind SRAM",
             {lui(1, sram_word), load(2, 2, 1, 0), csrr(3, trap_vector),
              addi(4, 3, 1), jal(0, 0)},
             {{0, 1, sram_word},
              {4, 2, 0x80010145u},
              {8, 3, 0x100},
              {12, 4, 0x101},
              {16},
              {16}},
             {{4, false, 15, 0, sram_word}});
        wait_until(
            [this]
            {
                return !data_responses.empty();
            },
            "waiting for SRAM load before the CSR read");
        for (unsigned i = 0; i < 16; ++i)
            tick();
        expect_value(retired, 1, "retirement before older SRAM response");
        block_data_response = false;
        finish();

        fast_data = false;
        fast_fetch = false;
    }

    void data_access_faults()
    {
        fast_fetch = true;
        io_data = 0x80;
        for (const bool writing : {false, true})
        {
            boot("delayed data access fault squashes younger MMIO and SRAM "
                 "requests",
                 {lui(1, io_word), lui(2, sram_word), addi(3, 0, 42),
                  writing ? store(0, 1, 3, 2) : load(0, 3, 1, 2),
                  load(2, 0, 1, 0), store(2, 2, 3, 0)},
                 {{0, 1, io_word},
                  {4, 2, sram_word},
                  {8, 3, 42},
                  {0x100, 4, 12},
                  {0x104, 5, writing ? 7u : 5u},
                  {0x108, 6, io_word + 2},
                  {0x10c, 7, 42},
                  {0x110},
                  {0x110}},
                 {{12, writing, 4, writing ? 42u << 16 : 0u, io_word, true}});
            program(0x100, {csrr(4, trap_pc), csrr(5, trap_cause),
                            csrr(6, trap_value), addi(7, 3, 0), jal(0, 0)});
            finish();
            expect_value(io_data, 0x80, "faulting store side effect");
        }
        fast_fetch = false;
    }

    void memory_accesses()
    {
        io_data = 0xa0785634u;
        boot("interlocked MMIO through independent bus stalls",
             {lui(1, io_word), addi(2, 0, -127), store(0, 1, 2, 3),
              load(0, 3, 1, 3), add(4, 3, 3), store(2, 1, 4, 0),
              load(2, 5, 1, 0), add(6, 4, 5), load(3, 0, 1, 1), jal(0, 0)},
             {{0, 1, io_word},
              {4, 2, 0xffffff81u},
              {8},
              {12, 3, 0xffffff81u},
              {16, 4, 0xffffff02u},
              {20},
              {24, 5, 0xffffff02u},
              {28, 6, 0xfffffe04u},
              {32},
              {36},
              {36}},
             {{8, true, 8, 0x81000000u},
              {12, false, 8},
              {20, true, 15, 0xffffff02u},
              {24, false, 15},
              {32, false, 2}});
        finish();
        expect_value(io_data, 0xffffff02u, "MMIO word");
    }

    void redirects()
    {
        for (bool streaming : {false, true})
        {
            fast_fetch = streaming;
            boot("backward loop exits to exactly one MMIO store",
                 {lui(1, io_word), addi(2, 0, 3), addi(2, 2, -1),
                  branch(1, 2, 0, -4), store(2, 1, 2, 0), jal(0, 0)},
                 {{0, 1, io_word},
                  {4, 2, 3},
                  {8, 2, 2},
                  {12},
                  {8, 2, 1},
                  {12},
                  {8, 2, 0},
                  {12},
                  {16},
                  {20}},
                 {{16, true, 15, 0}});
            finish();
            if (streaming && !TEST_UARCH_ICACHE_INDEX_BITS &&
                TEST_UARCH_FETCH && TEST_UARCH_FORWARDING)
            {
                const unsigned branch_interval =
                    TEST_UARCH_BRANCH_PREDICT ? 2 : 4;
                const unsigned redirect_delay =
                    TEST_UARCH_REDIRECT_OFFER ? 0 : 1;
                expect_value(
                    retire_cycles[4] - retire_cycles[3],
                    branch_interval + redirect_delay,
                    "taken backward branch target retirement interval");
            }
        }
        fast_fetch = false;
        boot("taken branches and jumps discard younger instructions",
             {lui(1, io_word), addi(2, 0, -1), branch(4, 2, 0, 2),
              branch(2, 2, 0, 12), store(2, 1, 2, 0), 0, jal(3, 12),
              addi(3, 0, 99), store(2, 1, 2, 0), jalr(4, 3, 16),
              load(2, 0, 1, 0), auipc(5, 0x1000), jal(0, -4)},
             {{0, 1, io_word},
              {4, 2, 0xffffffffu},
              {8},
              {12},
              {24, 3, 28},
              {36, 4, 40},
              {44, 5, 0x102cu},
              {48},
              {44, 5, 0x102cu}});
        finish();
    }

    // Observe the successor requested on the instruction bus. A correct
    // retirement trace alone would also pass with the predictor disabled.
    void expect_successor(uint32_t pc, uint32_t successor) const
    {
        for (auto i = fetches.size(); i > 1; --i)
            if (fetches[i - 2] == pc)
            {
                expect_value(fetches[i - 1], successor,
                             "predicted successor fetch");
                return;
            }
        expect(false, "missing fetch or successor");
    }

    void dynamic_predictions()
    {
        fast_fetch = true;
        fast_data = true;
        // The second trip looks up the JAL after its first retirement.
        // A hit issues the target with no prediction bubble.
        boot("trained direct JAL keeps the link and streams its target",
             {addi(1, 0, 1), addi(2, 1, 1), addi(3, 2, 1), addi(4, 3, 1),
              jal(5, -16)},
             {{0, 1, 1},
              {4, 2, 2},
              {8, 3, 3},
              {12, 4, 4},
              {16, 5, 20},
              {0, 1, 1},
              {4, 2, 2},
              {8, 3, 3},
              {12, 4, 4},
              {16, 5, 20},
              {0, 1, 1}});
        finish();
        expect_successor(16, 0);
        expect_value(retire_cycles[10] - retire_cycles[9], 1,
                     "trained JAL target retirement interval");

        // Re-enter through two sequential words so that the synchronous
        // lookup has advanced beyond the cold start of the new stream.
        boot("trained not-taken backward branch changes direction",
             {addi(1, 0, 2), addi(1, 1, -1), addi(0, 0, 0), branch(0, 1, 0, -8),
              jal(0, -12)},
             {{0, 1, 2},
              {4, 1, 1},
              {8},
              {12},
              {16},
              {4, 1, 0},
              {8},
              {12},
              {4, 1, 0xffffffffu},
              {8}});
        wait_for_wb(16);
        program(16, {store(2, 0, 0, 0), 0});
        finish();
        // A static backward guess would have fetched the target from EX.
        expect_value(retire_cycles[8] - retire_cycles[7],
                     4 + !TEST_UARCH_REDIRECT_OFFER,
                     "trained not-taken branch repairs at WB");

        for (bool jump : {true, false})
        {
            const unsigned next = jump ? 80 : 16;
            const unsigned value = jump ? 16 : 41;
            boot(jump ? "stale JAL target repairs before a younger store"
                      : "stale JAL entry on an ALU instruction",
                 {lui(1, io_word), addi(2, 0, 7), addi(0, 0, 0), jal(3, 52)},
                 {{0, 1, io_word},
                  {4, 2, 7},
                  {8},
                  {12, 3, 16},
                  {64},
                  {0, 1, io_word},
                  {4, 2, 7},
                  {8},
                  {12, 3, value},
                  {next, 5, value + 1},
                  {next + 4}});
            program(64, {jal(0, -64)});
            program(next, {addi(5, 3, 1), jal(0, 0)});
            // Only future reads see these replacements. The two original
            // jumps have each reached WB before their own word changes.
            wait_for_wb(12);
            program(12, {jump ? jal(3, 68) : addi(3, 0, 41)});
            wait_for_wb(64);
            program(64, {store(2, 1, 2, 0), 0});
            finish();
            expect_successor(12, 64);
            expect_value(retire_cycles[4] - retire_cycles[3],
                         2 + !TEST_UARCH_REDIRECT_OFFER,
                         "cold direct JAL predicts in EX");
        }

        prediction_misses();
        delayed_branch();
        fast_fetch = false;
        fast_data = false;
    }

    void prediction_misses()
    {
        const auto nop = addi(0, 0, 0);
        // The plain instruction at base+12 shares the JAL's index. Neither
        // it nor the JALR that repeats the loop should steer the next fetch.
        constexpr int base = 4 * TEST_UARCH_BRANCH_TARGET_BUFFER;
        boot("BTB checks the full tag and never trains JALR",
             {nop, nop, nop, jal(0, base - 12)}, {{0}, {4}, {8}, {12}});
        program(base, {nop, nop, nop, nop, jalr(0, 0, base)});
        for (unsigned lap = 0; lap < 2; ++lap)
            retirements.insert(
                retirements.end(),
                {{base}, {base + 4}, {base + 8}, {base + 12}, {base + 16}});
        finish();
        expect_successor(base + 12, base + 16);
        expect_value(retire_cycles[8] - retire_cycles[7], 1,
                     "a different tag needs no repair");
        expect_successor(base + 16, base + 20);

        // First visit to 16 redirects in EX while fetch looks ahead to
        // trained PC 28. On the next visit the BTB takes 16 -> 64 while
        // looking ahead to trained PC 20. Both lookups must be discarded.
        boot("redirect and taken prediction discard the old lookup",
             {jal(0, 28), nop, nop, nop, jal(0, 48), jal(0, -16)},
             {{0}, {28}, {4}, {8}, {12}, {16}, {64}, {68}});
        program(28, {jal(0, -24)});
        program(64, {nop, nop, jal(0, -52)});
        wait_for_wb(68);
        expect_successor(68, 72);
        retirements.insert(retirements.end(),
                           {{72}, {20}, {4}, {8}, {12}, {16}, {64}, {68}});
        finish();
        expect_successor(16, 64);
        expect_successor(64, 68);

        // A taken misaligned branch reaches WB but never retires. Reading
        // its trap PC into r1 makes the second visit fall through.
        boot("faulting branch cannot train the BTB",
             {addi(1, 0, 0), nop, nop, branch(0, 1, 0, 18), nop},
             {{0, 1, 0},
              {4},
              {8},
              {0x100, 1, 12},
              {0x104},
              {4},
              {8},
              {12},
              {16}});
        program(0x100, {csrr(1, trap_pc), jal(0, -256)});
        finish();
        expect_successor(12, 16);
    }

    void delayed_branch()
    {
        enum Recovery
        {
            resume,
            interrupt,
            restart
        };
        ram_data = 42;
        for (auto action : {resume, interrupt, restart})
        {
            // First visit trains 24 -> 64. The return path clears r2 and
            // issues a slow load before the same branch falls through.
            block_data_response = true;
            boot("trained forward branch exits behind a delayed load",
                 {lui(1, sram_word), addi(2, 0, 1), csrw(interrupt_enable, 2),
                  jal(0, 12), addi(2, 0, 0), load(2, 3, 1, 0),
                  branch(1, 2, 0, 40), addi(4, 3, 1), jal(0, 0)},
                 {{0, 1, sram_word},
                  {4, 2, 1},
                  {8},
                  {12},
                  {24},
                  {64},
                  {16, 2, 0},
                  {20, 3, 42},
                  {24}},
                 {{20, false, 15, 0, sram_word}});
            program(64, {jal(0, -48)});
            wait_for_wb(64);
            // The trained target now contains a forbidden store and an
            // illegal instruction. Neither may escape the branch barrier.
            program(64, {store(2, 1, 2, 0), 0});
            if (action == restart)
                blocked_instruction = 64;
            wait_until(
                [this]
                {
                    return !data_responses.empty();
                },
                "waiting for the older SRAM load");
            for (unsigned i = 0; i < 8; ++i)
                tick();
            expect_value(retired, 7, "retirements with the load held");
            block_data_response = false;
            if (action == restart)
            {
                expect(held_instruction == 64, "missing held BTB target");
                blocked_instruction.reset();
                boot("reset discards a live prediction and outstanding load",
                     {jal(0, 16)}, {{0}, {16}, {20}, {24, 3, 9}, {28}});
                program(16, {addi(0, 0, 0), addi(0, 0, 0), addi(3, 0, 9),
                             jal(0, 0)});
                finish();
                expect_successor(24, 28);
                continue;
            }
            expect_successor(24, 64);
            if (action == interrupt)
            {
                program(0x100, {csrr(6, trap_pc), csrr(7, trap_cause), tret});
                retirements.insert(
                    retirements.end(),
                    {{0x100, 6, 28}, {0x104, 7, external_interrupt}, {0x108}});
                wait_for_wb(24);
                irq_external = true;
                tick();
                irq_external = false;
            }
            retirements.insert(retirements.end(), {{28, 4, 43}, {32}});
            finish();
            expect_value(ram_data, 42, "wrong-path store changed SRAM");
        }
    }

    void successive_traps()
    {
        boot("TRET clears active trap state", {0, 0, jal(0, 0)},
             {{0x100, 1, 0},
              {0x104, 1, 4},
              {0x108},
              {0x10c},
              {0x100, 1, 4},
              {0x104, 1, 8},
              {0x108},
              {0x10c},
              {8},
              {8}});
        program(0x100,
                {csrr(1, trap_pc), addi(1, 1, 4), csrw(trap_pc, 1), tret});
        finish();
    }

    void trap(std::string_view name, uint32_t instruction, unsigned cause,
              uint32_t value)
    {
        // The first instruction after the fault touches MMIO only after TRET.
        boot(name,
             {lui(1, io_word), addi(2, 0, 0x183), csrw(trap_vector, 2),
              csrr(9, trap_vector), addi(3, 0, 0x5a), instruction,
              store(2, 1, 3, 0), jal(0, 0)},
             {{0, 1, io_word},
              {4, 2, 0x183},
              {8},
              {12, 9, 0x180},
              {16, 3, 0x5a},
              {0x180, 4, 20},
              {0x184, 5, cause},
              {0x188, 6, value},
              {0x18c, 4, 24},
              {0x190},
              {0x194},
              {24},
              {28},
              {28}},
             {{24, true, 15, 0x5a}});
        program(0x180,
                {csrr(4, trap_pc), csrr(5, trap_cause), csrr(6, trap_value),
                 addi(4, 4, 4), csrw(trap_pc, 4), tret});
        finish();
    }

    void misaligned_return()
    {
        boot("misaligned return faults inside the handler", {0},
             {{0x100, 1, 3}, {0x104}, {0x108, 2, 3}});
        program(0x100, {addi(1, 0, 3), csrw(trap_pc, 1), csrr(2, trap_pc), tret,
                        store(2, 0, 1, 0)});
        wait_until(
            [this]
            {
                return dut.halted;
            },
            "waiting for misaligned TRET halt");
        expect_value(retired, retirements.size(),
                     "retirements before misaligned return");
    }

    void double_fault()
    {
        boot("second fault while handling a trap halts the core",
             {lui(1, io_word), 0, store(2, 1, 0, 0)},
             {{0, 1, io_word}, {0x100, 2, 4}, {0x104, 3, 2}, {0x108, 4, 0}});
        program(0x100, {csrr(2, trap_pc), csrr(3, trap_cause),
                        csrr(4, trap_value), 0, store(2, 1, 0, 0)});
        wait_until(
            [this]
            {
                return dut.halted;
            },
            "waiting for double fault halt");
        expect_value(retired, retirements.size(), "retirements before halt");
        for (unsigned remaining = 24; remaining > 0; --remaining)
        {
            tick();
            expect(dut.halted, "halt did not persist until reset");
        }

        boot("reset clears halt and trap state", {0, store(2, 0, 0, 0)},
             {{0x100, 1, 0}, {0x104, 2, 2}, {0x108, 3, 0}, {0x10c}, {0x10c}});
        program(0x100, {csrr(1, trap_pc), csrr(2, trap_cause),
                        csrr(3, trap_value), jal(0, 0)});
        finish();
    }

    void resets()
    {
        boot("reset cancels an accepted instruction read", {addi(1, 0, 17)},
             {});
        wait_until(
            [this]
            {
                return !instruction_responses.empty();
            },
            "waiting for an accepted instruction read");
        boot("fetch uses the reset address and the new instruction word",
             {addi(1, 0, 29), jal(0, 0)}, {{0, 1, 29}, {4}, {4}});
        finish();

        io_data = 0xa0785634u;
        boot("reset discards a pending store acknowledgment",
             {lui(1, io_word), addi(2, 0, 0x45), store(0, 1, 2, 2)},
             {{0, 1, io_word}, {4, 2, 0x45}, {8}}, {{8, true, 4, 0x00450000u}});
        wait_until(
            [this]
            {
                return !data_responses.empty();
            },
            "waiting for an accepted store");
        expect_value(io_data, 0xa0455634u,
                     "MMIO word with a pending store ack");
        expect_value(retired, 2, "retirements while store ack is pending");
        boot("reset preserves accepted store bytes",
             {lui(1, io_word), load(3, 3, 1, 2), jal(0, 0)},
             {{0, 1, io_word}, {4, 3, 0x45}, {8}, {8}}, {{4, false, 4}});
        finish();

        boot("reset discards a pending load response",
             {lui(1, io_word), load(2, 3, 1, 0)},
             {{0, 1, io_word}, {4, 3, 0xa0455634u}}, {{4, false, 15}});
        wait_until(
            [this]
            {
                return !data_responses.empty();
            },
            "waiting for an accepted load");
        boot("no load writeback survives reset", {addi(3, 0, -1), jal(0, 0)},
             {{0, 3, 0xffffffffu}, {4}, {4}});
        finish();
    }

    void enter_rewritten_code()
    {
        // Execute an unchanged indirect jump twice. Each store replaces
        // the target word. A read already accepted retains its old data.
        const uint32_t first = addi(5, 0, 1);
        const uint32_t second = addi(5, 0, 2);
        fast_fetch = true;
        for (bool fast : {true, false})
        {
            fast_data = fast;
            boot(
                "JALR after a store to coherent executable RAM",
                {lui(2, first), addi(2, 2, first & 0xfff),
                 store(2, 0, 2, code_word), jalr(0, 0, code_word)},
                {{0, 2, first & ~0xfffu}, {4, 2, first}, {8}, {12}, {64, 5, 1}},
                {{8, true, 15, first, code_word}});
            program(code_word, {addi(5, 0, 0), lui(2, second), jalr(0, 0, 4)});
            finish();

            // Keep the same core and predictor state for the second visit.
            retirements.insert(retirements.end(), {{68, 2, second & ~0xfffu},
                                                   {72},
                                                   {4, 2, second},
                                                   {8},
                                                   {12},
                                                   {64, 5, 2}});
            data_accesses.push_back({8, true, 15, second, code_word});
            finish();
        }
        fast_fetch = false;
        fast_data = false;
    }

    void boot(std::string_view name, std::initializer_list<uint32_t> words,
              std::initializer_list<Retirement> trace,
              std::initializer_list<DataAccess> accesses = {})
    {
        scenario = name;
        reset_address_reads = 0;
        fetches.clear();
        instructions.clear();
        program(0, words);
        retirements = trace;
        data_accesses = accesses;
        retired = 0;
        accepted_data = 0;
        completed_data = 0;
        data_accept_cycles.clear();
        retire_cycles.clear();
        tick(true);
        expect(!dut.halted, "reset left the core halted");
    }

    void program(uint32_t address, std::initializer_list<uint32_t> words)
    {
        for (const uint32_t word : words)
        {
            instructions[address] = word;
            address += 4;
        }
    }

    void finish()
    {
        wait_until(
            [this]
            {
                return retired == retirements.size() || dut.halted;
            },
            "waiting for the retirement trace");
        expect(!dut.halted, "core halted unexpectedly");
        expect_value(accepted_data, data_accesses.size(),
                     "accepted data requests");
        expect_value(completed_data, data_accesses.size(), "data responses");
    }

    template <typename Condition>
    void wait_until(Condition condition, std::string_view reason)
    {
        for (unsigned remaining = wait_limit; !condition() && remaining > 0;
             --remaining)
            tick();
        expect(condition(), reason);
    }

    void expect(bool condition, std::string_view message) const
    {
        if (!condition)
        {
            std::cerr << scenario << ", cycle " << cycle << ": " << message
                      << '\n';
            std::exit(1);
        }
    }

    void expect_value(uint32_t got, uint32_t expected,
                      std::string_view name) const
    {
        if (got != expected)
        {
            std::cerr << scenario << ", cycle " << cycle << ": " << name
                      << " expected 0x" << std::hex << expected << ", got 0x"
                      << got << '\n';
            std::exit(1);
        }
    }

    void check_retirement()
    {
        if (!dut.retire_valid)
        {
            expect(!dut.wb_write, "register write without retirement");
            return;
        }
        expect(retired < retirements.size(), "unexpected instruction retired");
        const auto &expected = retirements[retired];
        expect_value(dut.retire_pc, expected.pc, "retired PC");
        if (completed_data < data_accesses.size())
            expect(data_accesses[completed_data].pc != expected.pc,
                   "memory instruction retired without its response");

        expect_value(dut.wb_write, expected.rd != 0, "writeback enable");
        if (expected.rd != 0)
        {
            expect_value(dut.wb_rd, expected.rd, "writeback register");
            expect_value(dut.wb_data, expected.data, "writeback value");
        }
        retire_cycles.push_back(cycle);
        ++retired;
    }

    void check_instruction_request()
    {
        if (held_instruction)
        {
            expect(dut.imem_req_valid,
                   "stalled instruction request lost valid");
            expect_value(dut.imem_req_addr, *held_instruction,
                         "stalled instruction request address");
        }
        if (!dut.imem_req_valid)
            return;

        const uint32_t address = dut.imem_req_addr;
        expect((address & 3u) == 0, "misaligned instruction request");
        if (dut.imem_req_ready)
        {
            if (TEST_UARCH_BRANCH_TARGET_BUFFER)
                fetches.push_back(address);
            reset_address_reads += address == 0;
            const auto it = instructions.find(address);
            constexpr unsigned credits =
                TEST_UARCH_FETCH ? TEST_UARCH_FETCH_DEPTH : 1;
            expect(instruction_responses.size() < credits,
                   "instruction port exceeded its credits");
            instruction_responses.push_back(
                {cycle + (fast_fetch ? 1u : 3u),
                 it != instructions.end() ? it->second : 0u});
            held_instruction.reset();
            instruction_stalls = 0;
        }
        else
        {
            held_instruction = address;
            ++instruction_stalls;
        }
    }

    void check_data_request()
    {
        const BusRequest request{dut.dmem_req_addr, dut.dmem_req_write != 0,
                                 dut.dmem_req_mask, dut.dmem_req_data};
        if (held_data)
        {
            expect(dut.dmem_req_valid, "stalled data request lost valid");
            expect_value(request.address, held_data->address,
                         "stalled address");
            expect_value(request.write, held_data->write, "stalled write flag");
            expect_value(request.mask, held_data->mask, "stalled byte mask");
            expect_value(request.data, held_data->data, "stalled store data");
        }
        if (!dut.dmem_req_valid)
            return;

        expect(accepted_data < data_accesses.size(), "unexpected data request");
        const auto &expected = data_accesses[accepted_data];
        expect_value(request.address, expected.address, "data bus address");
        expect_value(request.write, expected.write, "MMIO write flag");
        expect_value(request.mask, expected.mask, "MMIO byte mask");

        uint32_t lanes = 0;
        for (unsigned lane = 0; lane < 4; ++lane)
            if (request.mask & (1u << lane))
                lanes |= 0xffu << (8 * lane);
        if (request.write)
            expect_value(request.data & lanes, expected.data,
                         "MMIO store bytes");

        if (dut.dmem_req_ready)
        {
            const uint32_t poison = 0xdeadbeefu;
            uint32_t &word = request.address == code_word
                                 ? instructions.at(code_word)
                             : request.address == io_word ? io_data
                                                          : ram_data;
            if (request.write && !expected.fault)
                word = (word & ~lanes) | (request.data & lanes);
            expect(data_responses.size() < TEST_UARCH_DATA_OUTSTANDING,
                   "data port exceeded its credits");
            data_responses.push_back(
                {cycle + (fast_data ? 1u : 7u),
                 request.write ? poison : (word & lanes) | (poison & ~lanes),
                 expected.fault});
            data_accept_cycles.push_back(cycle);
            ++accepted_data;
            held_data.reset();
            data_stalls = 0;
        }
        else
        {
            held_data = request;
            ++data_stalls;
        }
    }

    void tick(bool reset = false)
    {
        dut.clk = 0;
        dut.reset = reset;
        dut.irq_external = irq_external;
        // Unless fast memory is selected, ready waits for a stable offer.
        // The two ports have independent stalls and response latencies.
        dut.imem_req_ready = reset || fast_fetch || instruction_stalls >= 2;
        dut.dmem_req_ready = reset || fast_data || data_stalls >= 5;
        dut.imem_rsp_valid = !reset && !instruction_responses.empty() &&
                             cycle >= instruction_responses.front().cycle;
        dut.imem_rsp_data =
            dut.imem_rsp_valid ? instruction_responses.front().data : 0;
        dut.dmem_rsp_valid = !reset && !block_data_response &&
                             !data_responses.empty() &&
                             cycle >= data_responses.front().cycle;
        dut.dmem_rsp_data =
            dut.dmem_rsp_valid ? data_responses.front().data : 0;
        dut.dmem_rsp_fault = dut.dmem_rsp_valid && data_responses.front().fault;
        dut.eval();
        dut.dmem_req_can_fault = dut.dmem_req_addr != sram_word;
        dut.eval();
        if (!reset && dut.imem_req_valid &&
            blocked_instruction == dut.imem_req_addr)
        {
            dut.imem_req_ready = false;
            dut.eval();
        }

#if CORE_CAPTURE_VCD
        trace.dump(trace_tick++);
#endif
        if (reset)
        {
            expect(!dut.imem_req_valid && !dut.dmem_req_valid &&
                       !dut.retire_valid && !dut.wb_write,
                   "reset allowed a request, retirement, or writeback");
            held_instruction.reset();
            held_data.reset();
            instruction_responses.clear();
            data_responses.clear();
            instruction_stalls = 0;
            data_stalls = 0;
        }
        else
        {
            if (dut.imem_rsp_valid)
                instruction_responses.pop_front();
            if (dut.dmem_rsp_valid)
            {
                data_responses.pop_front();
                ++completed_data;
            }
            check_retirement();
            check_instruction_request();
            check_data_request();
        }

        dut.clk = 1;
        dut.eval();
#if CORE_CAPTURE_VCD
        trace.dump(trace_tick++);
#endif
        ++cycle;
    }

#if CORE_CAPTURE_VCD
    VerilatedVcdC trace;
    uint64_t trace_tick = 0;
#endif
    Vrisc_doom_core dut;
    std::unordered_map<uint32_t, uint32_t> instructions;
    std::vector<Retirement> retirements;
    std::vector<DataAccess> data_accesses;
    std::optional<uint32_t> held_instruction;
    std::optional<uint32_t> blocked_instruction;
    std::optional<BusRequest> held_data;
    std::deque<Response> instruction_responses;
    std::deque<Response> data_responses;
    std::vector<unsigned> data_accept_cycles;
    std::vector<unsigned> retire_cycles;
    std::vector<uint32_t> fetches;
    uint32_t io_data = 0;
    uint32_t ram_data = 0;
    bool block_data_response = false;
    unsigned reset_address_reads = 0;
    unsigned cycle = 0;
    bool fast_fetch = false;
    bool fast_data = false;
    bool irq_external = false;
    unsigned instruction_stalls = 0;
    unsigned data_stalls = 0;
    unsigned retired = 0;
    unsigned accepted_data = 0;
    unsigned completed_data = 0;
    std::string_view scenario;
};
} // namespace

int main(int argc, char **argv)
{
    VerilatedContext context;
    context.threads(1);
#if CORE_CAPTURE_VCD
    if (argc != 2)
        return 2;
    context.traceEverOn(true);
#endif
    CoreTest test(context);
#if CORE_CAPTURE_VCD
    test.capture(argv[1]);
#endif
    test.run();
#if !CORE_CAPTURE_VCD
    if (argc > 1)
        context.coveragep()->write(argv[1]);
#endif
}
