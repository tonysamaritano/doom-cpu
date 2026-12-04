#include "machine.h"

namespace rd
{
static uint32_t extend(uint32_t value, unsigned bits)
{
    const uint32_t sign = 1u << (bits - 1);
    return (value ^ sign) - sign;
}

static uint32_t multiply_divide(unsigned op, uint32_t a, uint32_t b)
{
    const int64_t sa = static_cast<int32_t>(a), sb = static_cast<int32_t>(b);
    // Widen signed arithmetic before dividing, including INT_MIN / -1.
    switch (op)
    {
    case 0:
        return a * b;
    case 1:
        return static_cast<uint64_t>(sa * sb) >> 32;
    case 2:
        return static_cast<uint64_t>(sa * int64_t{b}) >> 32;
    case 3:
        return (uint64_t{a} * b) >> 32;
    case 4:
        return b ? static_cast<uint32_t>(sa / sb) : UINT32_MAX;
    case 5:
        return b ? a / b : UINT32_MAX;
    case 6:
        return b ? static_cast<uint32_t>(sa % sb) : a;
    default:
        return b ? a % b : a;
    }
}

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

void Cpu::step(Bus &bus)
{
    if (halted)
        return;
    bus.tick();
    const uint32_t word = bus.fetch(pc);
    const unsigned rd = (word >> 7) & 31, fn = (word >> 12) & 7;
    const unsigned rs1 = (word >> 15) & 31, rs2 = (word >> 20) & 31;
    const uint32_t a = regs[rs1], b = regs[rs2];
    const uint32_t upper = word >> 25, imm = extend(word >> 20, 12);
    const uint32_t split = extend((upper << 5) | rd, 12);
    uint32_t next = pc + 4, result = 0;
    bool write = true;
    auto illegal = [&]
    {
        trap(2, word);
    };
    switch (word & 127)
    {
    case 0x01: // register arithmetic
        switch ((upper << 3) | fn)
        {
        case 0:
            result = a + b;
            break;
        case 1:
            result = a - b;
            break;
        case 2:
            result = a & b;
            break;
        case 3:
            result = a | b;
            break;
        case 4:
            result = a ^ b;
            break;
        case 5:
            result = a << (b & 31);
            break;
        case 6:
            result = a >> (b & 31);
            break;
        case 7:
            result = static_cast<int32_t>(a) >> (b & 31);
            break;
        case 8:
            result = static_cast<int32_t>(a) < static_cast<int32_t>(b);
            break;
        case 9:
            result = a < b;
            break;
        default:
            return illegal();
        }
        break;
    case 0x03: // immediate arithmetic
        if (fn >= 5 && upper)
            return illegal();
        switch (fn)
        {
        case 0:
            result = a + imm;
            break;
        case 2:
            result = a & imm;
            break;
        case 3:
            result = a | imm;
            break;
        case 4:
            result = a ^ imm;
            break;
        case 5:
            result = a << rs2;
            break;
        case 6:
            result = a >> rs2;
            break;
        case 7:
            result = static_cast<int32_t>(a) >> rs2;
            break;
        default:
            return illegal();
        }
        break;
    case 0x05: // lui
        result = word & 0xfffff000u;
        break;
    case 0x07: // auipc
        result = pc + (word & 0xfffff000u);
        break;
    case 0x09: // loads
    {
        if (fn > 4)
            return illegal();
        constexpr unsigned widths[] = {1, 2, 4, 1, 2};
        const unsigned size = widths[fn];
        const uint32_t address = a + imm;
        if (address & (size - 1))
            return trap(4, address);
        result = bus.load(address, size);
        if (fn < 2)
            result = extend(result, size * 8);
        break;
    }
    case 0x0b: // stores
    {
        if (fn > 2)
            return illegal();
        unsigned size = 1u << fn;
        uint32_t address = a + split;
        if (address & (size - 1))
            return trap(6, address);
        bus.store(address, size, b);
        write = false;
        break;
    }
    case 0x0d: // conditional branches
    {
        bool taken;
        switch (fn)
        {
        case 0:
            taken = a == b;
            break;
        case 1:
            taken = a != b;
            break;
        case 2:
            taken = static_cast<int32_t>(a) < static_cast<int32_t>(b);
            break;
        case 3:
            taken = static_cast<int32_t>(a) >= static_cast<int32_t>(b);
            break;
        case 4:
            taken = a < b;
            break;
        case 5:
            taken = a >= b;
            break;
        default:
            return illegal();
        }
        if (taken)
            next = pc + split * 2;
        write = false;
        break;
    }
    case 0x0f: // jal
        result = next;
        next = pc + extend(word >> 12, 20) * 2;
        break;
    case 0x11: // jalr
        if (fn != 0)
            return illegal();
        result = next;
        next = a + imm;
        break;
    case 0x13: // trap control
        if (fn == 0 && rs1 == 0 && imm < 4)
            result = csr[imm];
        else if (fn == 1 && rd == 0 && imm < 2)
            csr[imm] = imm == TrapVector ? a & ~3u : a;
        else if (word == 0x2013 && active)
        {
            next = csr[TrapPc];
            if (next & 3)
                return trap(0, next);
            active = false;
        }
        else
            return illegal();
        break;
    case 0x61: // M extension
        if (!bus.profile.multiply || upper)
            return illegal();
        result = multiply_divide(fn, a, b);
        break;
    default:
        return illegal();
    }
    if (next & 3)
        return trap(0, next);
    if (write && rd)
        regs[rd] = result;
    pc = next;
}
} // namespace rd
