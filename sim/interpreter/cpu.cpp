#include "machine.h"

namespace rd
{
void Cpu::trap(uint32_t cause, uint32_t value)
{
    if (active)
    {
        halted = true;
        return;
    }
    active = true;
    csr[TrapPc] = pc;
    csr[TrapCause] = cause;
    csr[TrapValue] = value;
    pc = csr[TrapVector];
}

bool Cpu::take_interrupt(const Bus &bus)
{
    if (!csr[InterruptEnable] || active || !bus.interrupt_pending())
        return false;
    trap(0x8000000b, 0);
    return true;
}

[[gnu::always_inline]] inline void Cpu::execute(Bus &bus,
                                                const Instruction &ins)
{
    const uint32_t a = regs[ins.rs1], b = regs[ins.rs2], imm = ins.immediate;
    const auto sa = static_cast<int32_t>(a), sb = static_cast<int32_t>(b);
    const auto addr = a + imm;
    uint32_t next = pc + 4, result = 0;
    using enum Op;
    switch (ins.op)
    {
    case Illegal:
        return trap(2, imm);
    case Add:
        result = a + b;
        break;
    case Sub:
        result = a - b;
        break;
    case And:
        result = a & b;
        break;
    case Or:
        result = a | b;
        break;
    case Xor:
        result = a ^ b;
        break;
    case Sll:
        result = a << (b & 31);
        break;
    case Srl:
        result = a >> (b & 31);
        break;
    case Sra:
        result = sa >> (b & 31);
        break;
    case Slt:
        result = sa < sb;
        break;
    case Sltu:
        result = a < b;
        break;
    case Addi:
        result = addr;
        break;
    case Andi:
        result = a & imm;
        break;
    case Ori:
        result = a | imm;
        break;
    case Xori:
        result = a ^ imm;
        break;
    case Slli:
        result = a << imm;
        break;
    case Srli:
        result = a >> imm;
        break;
    case Srai:
        result = sa >> imm;
        break;
    case Lui:
        result = imm;
        break;
    case Auipc:
        result = pc + imm;
        break;
    case Lb:
    case Lbu:
    case Lbux:
    case Lh:
    case Lhu:
    case Lw:
    {
        const unsigned width =
            ins.op == Lw ? 4 : (ins.op == Lh || ins.op == Lhu ? 2 : 1);
        const uint32_t address = ins.op == Lbux ? a + b : addr;
        if (address & (width - 1))
            return trap(4, address);
        const auto value = bus.load(address, width);
        if (!value)
            return trap(5, address);
        result = *value;
        if (ins.op == Lb)
            result = static_cast<int8_t>(result);
        else if (ins.op == Lh)
            result = static_cast<int16_t>(result);
        break;
    }
    case Sb:
    case Sh:
    case Sw:
    {
        const unsigned width = ins.op == Sw ? 4 : (ins.op == Sh ? 2 : 1);
        if (addr & (width - 1))
            return trap(6, addr);
        if (!bus.store(addr, width, b))
            return trap(7, addr);
        break;
    }
    case Beq:
        if (a == b)
            next = pc + imm;
        break;
    case Bne:
        if (a != b)
            next = pc + imm;
        break;
    case Blt:
        if (sa < sb)
            next = pc + imm;
        break;
    case Bge:
        if (sa >= sb)
            next = pc + imm;
        break;
    case Bltu:
        if (a < b)
            next = pc + imm;
        break;
    case Bgeu:
        if (a >= b)
            next = pc + imm;
        break;
    case Jal:
        result = next;
        next = pc + imm;
        break;
    case Jalr:
        result = next;
        next = addr;
        break;
    case Csrr:
        result = csr[imm];
        break;
    case Csrw:
        csr[imm] = a;
        if (imm == TrapVector)
            csr[imm] &= ~3u;
        else if (imm == InterruptEnable)
            csr[imm] &= 1;
        break;
    case Tret:
        if (!active)
            return trap(2, imm);
        next = csr[TrapPc];
        if (next & 3)
            return trap(0, next);
        active = false;
        break;
    case Spot:
        result = ((a >> 4) & 0xfc0u) | (a >> 26);
        break;
    case Fixmul:
        result = static_cast<uint64_t>(int64_t{sa} * sb) >> 16;
        break;
    case Fixdiv:
    {
        const uint32_t magnitude_a = sa < 0 ? 0u - a : a;
        const uint32_t magnitude_b = sb < 0 ? 0u - b : b;
        if ((magnitude_a >> 14) >= magnitude_b)
            result = (sa < 0) != (sb < 0) ? INT32_MIN : INT32_MAX;
        else
            result = (int64_t{sa} * 65536) / sb;
        break;
    }
    case Mul:
        result = a * b;
        break;
    case Mulh:
        result = static_cast<uint64_t>(int64_t{sa} * sb) >> 32;
        break;
    case Mulhsu:
        result = static_cast<uint64_t>(int64_t{sa} * b) >> 32;
        break;
    case Mulhu:
        result = (uint64_t{a} * b) >> 32;
        break;
    // Widen signed division so INT_MIN / -1 wraps to the specified result.
    case Div:
        result = b ? static_cast<uint32_t>(int64_t{sa} / sb) : UINT32_MAX;
        break;
    case Divu:
        result = b ? a / b : UINT32_MAX;
        break;
    case Rem:
        result = b ? static_cast<uint32_t>(int64_t{sa} % sb) : a;
        break;
    case Remu:
        result = b ? a % b : a;
        break;
    }
    if (next & 3)
        return trap(0, next);
    if (ins.rd)
        regs[ins.rd] = result;
    pc = next;
}

[[gnu::always_inline]] inline const Instruction *Cpu::execute_step(Bus &bus,
                                                                   bool clocked)
{
    bus.begin_cpu_step(clocked);
    const Instruction *ins = nullptr;
    if (!take_interrupt(bus))
    {
        ins = &bus.instruction(pc);
        execute(bus, *ins);
    }
    bus.end_cpu_step(clocked);
    return ins;
}

void Cpu::step(Bus &bus)
{
    if (!halted)
        execute_step(bus, bus.free_running());
}

uint64_t Cpu::run(Bus &bus, uint64_t budget)
{
    // The profile is immutable. Keep free-running device checks out of
    // the inner loop on machines that only advance active transfers.
    return bus.free_running() ? run_steps<true>(bus, budget)
                              : run_steps<false>(bus, budget);
}

template <bool Clocked> uint64_t Cpu::run_steps(Bus &bus, uint64_t budget)
{
    bus.yield_requested = false;
    uint64_t steps = 0;
    while (steps < budget && !halted && !bus.yield_requested)
    {
        const auto *executed = execute_step(bus, Clocked);
        ++steps;
        if (!executed)
            continue;
        const auto &ins = *executed;
        if (ins.op != Op::Beq || ins.immediate != uint32_t(-4) ||
            bus.yield_requested || budget - steps < 2 || !bus.can_skip_poll())
            continue;
        const uint32_t expected = regs[ins.rs1];
        if (ins.rs1 == ins.rs2 || expected != regs[ins.rs2])
            continue;

        // The load must leave the effective address and comparison operand
        // unchanged. The bus decides whether the read itself can be skipped.
        const auto &load = bus.instruction(pc);
        if (load.op != Op::Lw || !load.rd || load.rs1 == load.rd ||
            (ins.rs1 != load.rd && ins.rs2 != load.rd))
            continue;
        const uint32_t address = regs[load.rs1] + load.immediate;
        if (!(address & 3))
            steps += bus.skip_poll(address, expected, budget - steps);
    }
    return steps;
}
} // namespace rd
