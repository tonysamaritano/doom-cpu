#include "../muldiv/reference.hpp"
#include "Vrisc_doom_core.h"
#include "verilated_cov.h"
#include <array>
#include <cstdint>
#include <cstdlib>
#include <deque>
#include <iostream>
#include <optional>
#include <random>
#include <string_view>
#include <vector>

namespace
{
enum class Op
{
    Add,
    Sub,
    And,
    Or,
    Xor,
    Sll,
    Srl,
    Sra,
    Slt,
    Sltu,
    Addi,
    Andi,
    Ori,
    Xori,
    Slli,
    Srli,
    Srai,
    Lui,
    Auipc,
    Lb,
    Lh,
    Lw,
    Lbu,
    Lhu,
    Sb,
    Sh,
    Sw,
    Beq,
    Bne,
    Blt,
    Bge,
    Bltu,
    Bgeu,
    Jal,
    CsrWrite,
    Arithmetic
};

struct Instruction
{
    Op op;
    unsigned rd = 0;
    unsigned rs1 = 0;
    unsigned rs2 = 0;
    uint32_t immediate = 0;
};

constexpr uint32_t memory_base = 0x400;
constexpr uint32_t memory_start = memory_base - 64;
constexpr unsigned memory_register = 31;
constexpr uint32_t handler_pc = 0x1000;
constexpr uint32_t ack_address = 0x100;
constexpr unsigned ack_step = 3, handler_steps = 6;
constexpr std::array interrupt_setup{
    Instruction{Op::Lui, 1, 0, 0, handler_pc},
    Instruction{Op::CsrWrite, 0, 1, 0, 0}, // trap_vector
    Instruction{Op::Addi, 1, 0, 0, 1},
    Instruction{Op::CsrWrite, 0, 1, 0, 4}, // interrupt_enable
    Instruction{Op::Addi, memory_register, 0, 0, memory_base}};
using Memory = std::array<uint8_t, 128>;

constexpr unsigned index(Op op, Op first)
{
    return static_cast<unsigned>(op) - static_cast<unsigned>(first);
}

uint32_t encode(const Instruction &instruction)
{
    const auto [op, rd, rs1, rs2, immediate] = instruction;
    const uint32_t registers = (rs2 << 20) | (rs1 << 15) | (rd << 7);
    const uint32_t immediate_fields =
        ((immediate & 0xfffu) << 20) | (rs1 << 15) | (rd << 7);
    if (op == Op::Arithmetic)
    {
        if (immediate == arithmetic::FixMul || immediate == arithmetic::FixDiv)
            return registers | ((immediate == arithmetic::FixDiv) << 12) |
                   0x63u;
        return registers | (immediate << 12) | 0x61u;
    }
    if (op <= Op::Sltu)
    {
        const unsigned function = index(op, Op::Add);
        return ((function / 8) << 25) | ((function % 8) << 12) | registers | 1;
    }
    if (op <= Op::Srai)
    {
        constexpr std::array<unsigned, 7> functions{0, 2, 3, 4, 5, 6, 7};
        return immediate_fields | (functions[index(op, Op::Addi)] << 12) | 3;
    }
    if (op <= Op::Auipc)
        return immediate | (rd << 7) | (op == Op::Lui ? 5 : 7);
    if (op <= Op::Lhu)
        return immediate_fields | (index(op, Op::Lb) << 12) | 9;
    if (op == Op::Jal)
        return (((immediate >> 1) & 0xfffffu) << 12) | (rd << 7) | 15;
    if (op == Op::CsrWrite)
        return immediate_fields | 0x1013;

    const bool store = op <= Op::Sw;
    const uint32_t offset = store ? immediate : immediate >> 1;
    const unsigned function = store ? index(op, Op::Sb) : index(op, Op::Beq);
    return ((offset & 0xfe0u) << 20) | ((offset & 0x1fu) << 7) | registers |
           (function << 12) | (store ? 11 : 13);
}

unsigned width(Op op)
{
    switch (op)
    {
    case Op::Lb:
    case Op::Lbu:
    case Op::Sb:
        return 1;
    case Op::Lh:
    case Op::Lhu:
    case Op::Sh:
        return 2;
    default:
        return 4;
    }
}

constexpr uint32_t read_csr(unsigned reg, unsigned csr)
{
    return (csr << 20) | (reg << 7) | 0x13;
}

std::vector<Instruction> make_program(std::mt19937 &rng, bool interrupts)
{
    std::vector<Instruction> program;
    if (interrupts)
        program.assign(interrupt_setup.begin(), interrupt_setup.end());
    for (unsigned rd = 1; rd <= 28; ++rd)
    {
        const uint32_t value = rng();
        program.push_back({Op::Lui, rd, 0, 0, value & 0xfffff000u});
        program.push_back({Op::Addi, rd, rd, 0, value & 0x7ffu});
    }
    program.push_back({Op::Addi, 29, 0, 0, 0xffffffffu});
    program.push_back({Op::Addi, 30, 0, 0, 1});
    program.push_back({Op::Addi, memory_register, 0, 0, memory_base});

    // The signed and unsigned relations disagree for -1 and 1. The store
    // following a taken branch must never reach the data bus.
    constexpr std::array branches{Op::Beq, Op::Bne,  Op::Blt,
                                  Op::Bge, Op::Bltu, Op::Bgeu};
    for (const Op op : branches)
    {
        const unsigned first_rhs = op == Op::Beq || op == Op::Bne ? 29 : 30;
        program.push_back({op, 0, 29, first_rhs, 8});
        program.push_back({Op::Sw, 0, memory_register, 29});
        program.push_back({op, 0, 30, 29, 8});
        program.push_back({Op::Sw, 0, memory_register, 30});
    }
    program.push_back({Op::Addi, 28, 0, 0, 4});
    program.push_back({Op::Addi, 3, 3, 0, 1});
    program.push_back({Op::Addi, 28, 28, 0, 0xffffffffu});
    program.push_back({Op::Bne, 0, 28, 0, 0xfffffff8u});

    // Exercise each byte lane and both naturally aligned halfword lanes.
    for (const Op op : {Op::Lb, Op::Lh, Op::Lw, Op::Lbu, Op::Lhu})
        for (unsigned lane = 0; lane < 4; lane += width(op))
            program.push_back({op, 1 + lane, memory_register, 0, lane - 4u});
    for (const Op op : {Op::Sb, Op::Sh, Op::Sw})
        for (unsigned lane = 0; lane < 4; lane += width(op))
            program.push_back({op, 0, memory_register, 1 + lane, lane + 4u});

    unsigned last_rd = 1;
    constexpr unsigned op_count = index(Op::Sw, Op::Add) + 1;
    for (unsigned step = 0; step < 768; ++step)
    {
        const unsigned operation = step < op_count ? step : rng() % op_count;
        const auto op = static_cast<Op>(operation);
        const unsigned rd = step % 11 == 0 ? 0 : 1 + rng() % 28;
        const unsigned rs1 = step % 3 == 0 ? rng() % 32 : last_rd;
        const unsigned rs2 = rng() % 32;
        const uint32_t bits = rng();

        Instruction instruction{op, rd, rs1, rs2};
        if (op >= Op::Lb)
        {
            instruction.rs1 = memory_register;
            instruction.immediate = (bits % 128u & ~(width(op) - 1)) - 64u;
            if (op >= Op::Sb)
            {
                instruction.rd = 0;
                instruction.rs2 = last_rd;
            }
        }
        else if (op >= Op::Lui)
            instruction.immediate = bits & 0xfffff000u;
        else if (op >= Op::Slli)
            instruction.immediate = bits & 31u;
        else if (op >= Op::Addi)
            instruction.immediate = (bits & 0xfffu) - 0x800u;

        // Mix extension results into the existing load, store and ALU
        // dependency chains. Every enabled operation appears in each seed.
        if constexpr (TEST_MULDIV || TEST_DFIX)
        {
            constexpr unsigned integer_ops = TEST_MULDIV ? 8 : 0;
            constexpr unsigned fixed_ops = TEST_DFIX ? 2 : 0;
            if (step % 5 == 0 && step >= op_count)
            {
                const unsigned choice = (step / 5) % (integer_ops + fixed_ops);
                const unsigned function = choice < integer_ops ? choice
                                          : choice == integer_ops
                                              ? arithmetic::FixMul
                                              : arithmetic::FixDiv;
                instruction = {Op::Arithmetic, rd, rs1, rs2, function};
            }
        }
        program.push_back(instruction);
        if (instruction.rd != 0)
            last_rd = instruction.rd;
    }

    // Write the link and skip the next instruction, then retire the self-jump
    // as the final instruction in the scoreboard.
    program.push_back({Op::Jal, 1, 0, 0, 8});
    program.push_back({Op::Sw, 0, memory_register, 1});
    program.push_back({Op::Addi, 2, 1, 0, 1});
    program.push_back({Op::Jal});
    return program;
}

uint32_t extend(uint32_t value, unsigned bits)
{
    const uint32_t sign = 1u << (bits - 1);
    return (value ^ sign) - sign;
}

bool signed_less(uint32_t lhs, uint32_t rhs)
{
    return (lhs ^ 0x80000000u) < (rhs ^ 0x80000000u);
}

struct Access
{
    uint32_t address;
    unsigned width;
    bool write;
    uint32_t data;
};

struct Retirement
{
    uint32_t pc;
    unsigned rd;
    uint32_t data = 0;
    std::optional<Access> access;
};

struct Trace
{
    std::vector<Retirement> retired;
    Memory memory;
};

// Model the instructions selected by the generator, without decoding the
// words sent to the hardware. The reference memory uses byte addresses.
Trace reference(const std::vector<Instruction> &program, const Memory &initial)
{
    Trace trace{{}, initial};
    std::array<uint32_t, 32> registers{};
    uint32_t pc = 0;
    while (trace.retired.size() <= 2 * program.size())
    {
        const auto [op, rd, rs1, rs2, immediate] = program.at(pc / 4);
        const uint32_t a = registers[rs1];
        const uint32_t b =
            (op >= Op::Addi && op <= Op::Srai) ? immediate : registers[rs2];
        const unsigned shift = b % 32u;
        Retirement effect{pc, rd, 0, std::nullopt};
        uint32_t &value = effect.data;
        uint32_t next = pc + 4;
        switch (op)
        {
        case Op::Add:
        case Op::Addi:
            value = a + b;
            break;
        case Op::Sub:
            value = a - b;
            break;
        case Op::And:
        case Op::Andi:
            value = a & b;
            break;
        case Op::Or:
        case Op::Ori:
            value = a | b;
            break;
        case Op::Xor:
        case Op::Xori:
            value = a ^ b;
            break;
        case Op::Sll:
        case Op::Slli:
            value = a << shift;
            break;
        case Op::Srl:
        case Op::Srli:
            value = a >> shift;
            break;
        case Op::Sra:
        case Op::Srai:
            value = extend(a >> shift, 32 - shift);
            break;
        case Op::Slt:
            value = signed_less(a, b);
            break;
        case Op::Sltu:
            value = a < b;
            break;
        case Op::Lui:
            value = immediate;
            break;
        case Op::Auipc:
            value = pc + immediate;
            break;
        case Op::Lb:
        case Op::Lh:
        case Op::Lw:
        case Op::Lbu:
        case Op::Lhu:
        {
            const uint32_t address = a + immediate;
            const unsigned bytes = width(op);
            effect.access = Access{address, bytes, false, 0};
            for (unsigned offset = 0; offset < bytes; ++offset)
                value |=
                    uint32_t{trace.memory.at(address + offset - memory_start)}
                    << (8u * offset);
            if (op == Op::Lb || op == Op::Lh)
                value = extend(value, 8u * bytes);
            break;
        }
        case Op::Sb:
        case Op::Sh:
        case Op::Sw:
        {
            const uint32_t address = a + immediate;
            const unsigned bytes = width(op);
            effect.access = Access{address, bytes, true, b};
            for (unsigned offset = 0; offset < bytes; ++offset)
                trace.memory.at(address + offset - memory_start) =
                    static_cast<uint8_t>(b >> (8u * offset));
            break;
        }
        case Op::Beq:
            if (a == b)
                next = pc + immediate;
            break;
        case Op::Bne:
            if (a != b)
                next = pc + immediate;
            break;
        case Op::Blt:
            if (signed_less(a, b))
                next = pc + immediate;
            break;
        case Op::Bge:
            if (!signed_less(a, b))
                next = pc + immediate;
            break;
        case Op::Bltu:
            if (a < b)
                next = pc + immediate;
            break;
        case Op::Bgeu:
            if (a >= b)
                next = pc + immediate;
            break;
        case Op::Jal:
            value = next;
            next = pc + immediate;
            break;
        case Op::Arithmetic:
            value = arithmetic::reference(
                {static_cast<arithmetic::Operation>(immediate), a, b});
            break;
        case Op::CsrWrite:
            break;
        }
        if (rd != 0)
            registers[rd] = value;
        trace.retired.push_back(effect);
        if (pc == next && op == Op::Jal)
            return trace;
        pc = next;
    }
    std::cerr << "generated program did not reach its terminal jump\n";
    std::exit(1);
}

struct Response
{
    unsigned cycle;
    uint32_t data;
};

class DifferentialTest
{
  public:
    DifferentialTest(VerilatedContext &context, uint32_t seed, bool interrupts)
        : seed(seed), dut(&context), timing(seed ^ 0xab12c78du),
          irq_timing(seed ^ 0x575f32d1u), interrupts(interrupts)
    {
        std::mt19937 generator(seed);
        for (auto &byte : memory)
            byte = static_cast<uint8_t>(generator());
        memory[60] = 0x00;
        memory[61] = 0x80;
        memory[62] = 0xff;
        memory[63] = 0x7f;
        const auto program = make_program(generator, interrupts);
        trace = reference(program, memory);
        for (const auto &instruction : program)
            words.push_back(encode(instruction));
        for (unsigned index = 0; index < trace.retired.size(); ++index)
            if (trace.retired[index].access)
                access_steps.push_back(index);
        if (interrupts)
        {
            expect(words.size() <= handler_pc / 4, "handler overlaps program");
            words.resize(handler_pc / 4);
            // The handler borrows the foreground's constant SRAM base
            // register, then restores it before returning.
            const std::array<uint32_t, handler_steps> handler{
                read_csr(memory_register, 1), // trap_pc
                read_csr(memory_register, 2), // trap_cause
                read_csr(memory_register, 3), // trap_value
                encode({Op::Sw, 0, 0, 0, ack_address}),
                encode({Op::Addi, memory_register, 0, 0, memory_base}),
                0x00002013}; // tret
            words.insert(words.end(), handler.begin(), handler.end());
        }
    }

    void run()
    {
        dut.clk = 0;
        dut.reset = 1;
        dut.irq_external = 0;
        dut.imem_req_ready = 0;
        dut.imem_rsp_valid = 0;
        dut.imem_rsp_data = 0;
        dut.dmem_req_ready = 0;
        dut.dmem_req_can_fault = 0;
        dut.dmem_rsp_valid = 0;
        dut.dmem_rsp_fault = 0;
        dut.dmem_rsp_data = 0;
        dut.eval();
        edge();
        dut.reset = 0;

        while (retired < trace.retired.size())
        {
            ++cycle;
            expect(cycle < (interrupts ? 80 : 40) * trace.retired.size(),
                   "retirement timeout");
            dut.clk = 0;
            dut.irq_external = irq_deadline.has_value();
            dut.imem_req_ready = !interrupts || ready();
            dut.dmem_req_ready = ready();
            dut.imem_rsp_valid =
                reply(instruction_responses, dut.imem_rsp_data);
            dut.dmem_rsp_valid = reply(data_responses, dut.dmem_rsp_data);
            dut.eval();
            if (interrupts)
                maybe_assert_interrupt();

            expect(!dut.halted, "unexpected halt");
            service_instruction();
            if (dut.dmem_rsp_valid)
            {
                data_responses.pop_front();
                if (!ack_accepted)
                    ++completed_accesses;
            }
            if (dut.retire_valid)
                check_retirement();
            else
                expect(!dut.wb_write, "writeback outside retirement");
            if (dut.dmem_req_valid)
                service_data();
            edge();
        }
        if (interrupts)
        {
            expect(instruction_interrupts && data_interrupts,
                   "interrupts must exercise both instruction and data stalls");
            expect(!irq_deadline && handler_step == 0,
                   "interrupt still active after foreground completion");
        }
        if (TEST_UARCH_DATA_OUTSTANDING == 1)
            expect(!saw_data_overlap,
                   "single-credit data port accepted overlapping requests");
        else if (!interrupts && !TEST_UARCH_ICACHE_INDEX_BITS &&
                 TEST_UARCH_FETCH && TEST_UARCH_FORWARDING)
            expect(saw_data_overlap, "no pair of outstanding data requests");
        expect(accepted_accesses == access_steps.size() &&
                   completed_accesses == access_steps.size(),
               "foreground access scoreboard did not drain");
        expect(memory == trace.memory, "final data memory differs");
        dut.final();
    }

  private:
    void fail(std::string_view message) const
    {
        std::cerr << "seed 0x" << std::hex << seed << std::dec << ", cycle "
                  << cycle << ", retirement " << retired;
        if (interrupts)
            std::cerr << ", IRQ run, handler step " << handler_step;
        if (retired < trace.retired.size())
        {
            const uint32_t pc = trace.retired[retired].pc;
            std::cerr << std::hex << ", PC 0x" << pc << ", instruction 0x"
                      << words[pc / 4];
        }
        std::cerr << ": " << message;
    }

    void expect(bool pass, std::string_view message) const
    {
        if (!pass)
        {
            fail(message);
            std::cerr << '\n';
            std::exit(1);
        }
    }

    void expect_value(uint32_t actual, uint32_t expected,
                      std::string_view message) const
    {
        if (actual != expected)
        {
            fail(message);
            std::cerr << std::hex << ", expected 0x" << expected << ", got 0x"
                      << actual << '\n';
            std::exit(1);
        }
    }

    void edge()
    {
        dut.clk = 1;
        dut.eval();
    }

    bool ready()
    {
        // Bound backpressure so a timeout diagnoses a core failure.
        return cycle % 8 == 0 || timing() % 4 == 0;
    }

    bool reply(const std::deque<Response> &pending, uint32_t &data) const
    {
        if (pending.empty() || pending.front().cycle > cycle)
            return false;
        data = pending.front().data;
        return true;
    }

    Response delayed(uint32_t data)
    {
        const unsigned delay = 1 + timing() % 7;
        return {cycle + delay, data};
    }

    void maybe_assert_interrupt()
    {
        if (irq_deadline)
        {
            expect(cycle < *irq_deadline, "interrupt acknowledgement timeout");
            return;
        }
        if (handler_step != 0 || retired < interrupt_setup.size() ||
            retired + 4 >= trace.retired.size())
            return;

        const bool instruction_stall =
            (dut.imem_req_valid && !dut.imem_req_ready) ||
            (!instruction_responses.empty() && !dut.imem_rsp_valid);
        const bool data_stall =
            (dut.dmem_req_valid && !dut.dmem_req_ready) ||
            (!data_responses.empty() && !dut.dmem_rsp_valid);
        if (!(instruction_stall || data_stall) || irq_timing() % 24 != 0)
            return;
        if (data_stall)
            ++data_interrupts;
        else
            ++instruction_interrupts;
        irq_deadline = cycle + 256;
        dut.irq_external = 1;
        dut.eval();
    }

    void service_instruction()
    {
        if (dut.imem_rsp_valid)
            instruction_responses.pop_front();
        if (dut.imem_req_valid && dut.imem_req_ready)
        {
            constexpr unsigned credits =
                TEST_UARCH_FETCH ? TEST_UARCH_FETCH_DEPTH : 1;
            expect(instruction_responses.size() < credits,
                   "instruction port exceeded its credits");
            const uint32_t address = dut.imem_req_addr;
            expect(address % 4 == 0, "unaligned instruction request");
            const uint32_t word =
                address / 4 < words.size() ? words[address / 4] : 0;
            instruction_responses.push_back(
                interrupts ? delayed(word) : Response{cycle + 1, word});
        }
    }

    void service_data()
    {
        if (handler_step != 0)
            return service_ack();
        expect(accepted_accesses < access_steps.size(),
               "unexpected data request");
        const unsigned access_step = access_steps[accepted_accesses];
        expect(access_step >= retired, "data request accepted twice");
        const auto &access = trace.retired[access_step].access;
        const uint32_t address = access->address & ~3u;
        const unsigned lane = access->address % 4;
        const unsigned mask = ((1u << access->width) - 1) << lane;
        expect_value(dut.dmem_req_addr, address, "data request address");
        expect_value(dut.dmem_req_write, access->write,
                     "data request direction");
        expect_value(dut.dmem_req_mask, mask, "data request byte mask");
        if (access->write)
        {
            const uint32_t value_mask =
                0xffffffffu >> (32 - 8u * access->width);
            expect_value((dut.dmem_req_data >> (8u * lane)) & value_mask,
                         access->data & value_mask, "store bytes");
        }

        if (!dut.dmem_req_ready)
            return;
        expect(data_responses.size() < 2, "data port exceeded its credits");
        saw_data_overlap |= !data_responses.empty();
        ++accepted_accesses;
        // Unselected lanes can carry arbitrary values.
        uint32_t response = timing();
        for (unsigned slot = 0; slot < 4; ++slot)
        {
            if ((dut.dmem_req_mask & (1u << slot)) == 0)
                continue;
            auto &byte = memory.at(dut.dmem_req_addr + slot - memory_start);
            const unsigned shift = 8u * slot;
            if (dut.dmem_req_write)
                byte = static_cast<uint8_t>(dut.dmem_req_data >> shift);
            else
                response =
                    (response & ~(0xffu << shift)) | (uint32_t{byte} << shift);
        }
        data_responses.push_back(delayed(response));
    }

    void service_ack()
    {
        expect(handler_step == ack_step && irq_deadline && !ack_accepted,
               "unexpected handler data request");
        expect_value(dut.dmem_req_addr, ack_address, "IRQ ACK address");
        expect_value(dut.dmem_req_write, 1, "IRQ ACK direction");
        expect_value(dut.dmem_req_mask, 15, "IRQ ACK mask");
        expect_value(dut.dmem_req_data, 0, "IRQ ACK value");
        if (!dut.dmem_req_ready)
            return;
        expect(data_responses.empty() && accepted_accesses == retired_accesses,
               "IRQ handler overtook accepted foreground accesses");
        ack_accepted = true;
        data_responses.push_back(delayed(0));
        // Drop the level after the ACK store reaches the test device.
        irq_deadline.reset();
    }

    void check_writeback(unsigned rd, uint32_t data)
    {
        expect_value(dut.wb_write, rd != 0, "writeback enable");
        if (rd != 0)
        {
            expect_value(dut.wb_rd, rd, "destination register");
            expect_value(dut.wb_data, data, "writeback data");
        }
    }

    void check_handler()
    {
        if (handler_step == 0)
            expect(irq_deadline.has_value(),
                   "handler entered without a pending IRQ");
        expect_value(dut.retire_pc, handler_pc + 4 * handler_step,
                     "handler retirement PC");
        const std::array<uint32_t, handler_steps> data{
            trace.retired[retired].pc, 0x8000000bu, 0, 0, memory_base, 0};
        const bool write =
            handler_step < ack_step || handler_step == ack_step + 1;
        check_writeback(write ? memory_register : 0, data[handler_step]);
        expect(ack_accepted == (handler_step == ack_step) &&
                   data_responses.empty(),
               "handler retired with an incomplete or unexpected data access");
        ack_accepted = false;
        handler_step = (handler_step + 1) % handler_steps;
    }

    void check_retirement()
    {
        if (interrupts && (handler_step != 0 || dut.retire_pc == handler_pc))
            return check_handler();
        const Retirement &effect = trace.retired[retired];
        expect_value(dut.retire_pc, effect.pc, "retirement PC");
        check_writeback(effect.rd, effect.data);
        if (effect.access)
        {
            expect(retired_accesses < completed_accesses,
                   "instruction retired before its data response");
            ++retired_accesses;
        }
        ++retired;
    }

    uint32_t seed;
    Vrisc_doom_core dut;
    std::mt19937 timing, irq_timing;
    bool interrupts;
    Memory memory{};
    Trace trace;
    std::vector<uint32_t> words;
    std::vector<unsigned> access_steps;
    std::deque<Response> instruction_responses;
    std::deque<Response> data_responses;
    std::optional<unsigned> irq_deadline;
    unsigned cycle = 0;
    unsigned retired = 0;
    unsigned handler_step = 0;
    unsigned instruction_interrupts = 0, data_interrupts = 0;
    unsigned accepted_accesses = 0, completed_accesses = 0,
             retired_accesses = 0;
    bool ack_accepted = false;
    bool saw_data_overlap = false;
};
} // namespace

int main(int argc, char **argv)
{
    if (argc != 2)
        return 2;
    VerilatedContext context;
    context.threads(1);
    // Verilator reads pointers to each model's counters during write().
    // Keep every model alive at a stable address until then.
    std::deque<DifferentialTest> tests;
    for (const uint32_t seed :
         {0xa8c715u, 0x9e3779b9u, 0x740ce12au, 0x1836e77bu})
        for (bool interrupts : {false, true})
            tests.emplace_back(context, seed, interrupts).run();
    context.coveragep()->write(argv[1]);
}
