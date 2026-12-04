#include "../rtl/peripheral_test.h"
#include "profiles.h"
#include <cstdio>

namespace
{
// Sources are r1/r2. Use the published binary format, independently of the
// decoder.
constexpr uint32_t reg(unsigned op, unsigned fn, unsigned rd = 3)
{
    return (fn / 8 << 25) | (2 << 20) | (1 << 15) | ((fn % 8) << 12) |
           (rd << 7) | op;
}
constexpr uint32_t imm(unsigned op, unsigned fn, uint32_t value,
                       unsigned rd = 3, unsigned rs1 = 1)
{
    return (value << 20) | (rs1 << 15) | (fn << 12) | (rd << 7) | op;
}
constexpr uint32_t split(unsigned op, unsigned fn, uint32_t offset)
{
    return ((offset & 0xfe0) << 20) | (2 << 20) | (1 << 15) | (fn << 12) |
           ((offset & 31) << 7) | op;
}

struct Case
{
    rd::Bus bus;
    rd::Cpu cpu;
    Case(const rd::Profile &p, uint32_t word, uint32_t a = 0, uint32_t b = 0)
        : bus(p, {0, word}), cpu(p.rom.base + 4)
    {
        cpu.regs[1] = a;
        cpu.regs[2] = b;
        cpu.regs[3] = 0xdeadbeef;
    }
    void step()
    {
        cpu.step(bus);
    }

    void fault(unsigned cause, uint32_t value)
    {
        const auto pc = cpu.pc;
        const auto registers = cpu.regs;
        step();
        check(cpu.active && !cpu.halted &&
                  cpu.pc == cpu.csr[rd::Cpu::TrapVector],
              "fault entry");
        check(cpu.csr[rd::Cpu::TrapPc] == pc &&
                  cpu.csr[rd::Cpu::TrapCause] == cause &&
                  cpu.csr[rd::Cpu::TrapValue] == value,
              "precise trap metadata");
        check(cpu.regs == registers, "fault wrote a register");
    }
};

void result(const rd::Profile &p, uint32_t word, uint32_t a, uint32_t b,
            uint32_t expected, unsigned rd = 3)
{
    Case c(p, word, a, b);
    c.step();
    if (c.cpu.active || c.cpu.pc != p.rom.base + 8 ||
        c.cpu.regs[rd] != expected)
    {
        std::fprintf(stderr, "word %08x: actual %08x, expected %08x\n", word,
                     c.cpu.regs[rd], expected);
        check(false, "instruction result");
    }
}

void arithmetic(const rd::Profile &p)
{
    constexpr uint32_t a = 0x80000001;
    constexpr uint32_t expected[] = {
        0x80000022, 0x7fffffe0, 1,          0x80000021, 0x80000020,
        2,          0x40000000, 0xc0000000, 1,          0};
    for (unsigned fn = 0; fn < 10; ++fn)
        result(p, reg(1, fn), a, 33, expected[fn]);
    result(p, reg(1, 0, 0), 1, 2, 0, 0);
    result(p, reg(1, 1, 1), 2, 3, UINT32_MAX, 1);
    result(p, imm(3, 0, -1), 0, 0, UINT32_MAX);
    result(p, imm(3, 2, -2), a, 0, 0x80000000);
    result(p, imm(3, 3, -2), a, 0, UINT32_MAX);
    result(p, imm(3, 4, -1), a, 0, 0x7ffffffe);
    result(p, imm(3, 5, 31), a, 0, 0x80000000);
    result(p, imm(3, 6, 31), a, 0, 1);
    result(p, imm(3, 7, 31), a, 0, UINT32_MAX);
    result(p, 0xabcde185, 0, 0, 0xabcde000);
    result(p, 0xabcde187, 0, 0, 0xabcde004 + p.rom.base);

    constexpr uint32_t product_division[] = {21, 0, 0xfffffff9, 0xfffffff6,
                                             2,  0, UINT32_MAX, 0xfffffff9};
    for (unsigned fn = 0; fn < 8; ++fn)
    {
        const auto word = reg(0x61, fn);
        if (p.multiply)
        {
            result(p, word, -7, -3, product_division[fn]);
            result(p, reg(0x61, fn, 2), -7, -3, product_division[fn], 2);
            result(p, reg(0x61, fn, 0), -7, -3, 0, 0);
            if (fn >= 4)
                result(p, word, 37, 0, fn < 6 ? UINT32_MAX : 37);
        }
        else
        {
            Case c(p, word, p.ram.base, 5);
            c.bus.store(p.ram.base, 4, 0xfeed);
            c.fault(2, word);
            check(c.bus.load(p.ram.base, 4) == 0xfeed,
                  "disabled M modified SRAM");
        }
    }
    if (p.multiply)
    {
        result(p, reg(0x61, 4), 0x80000000, UINT32_MAX, 0x80000000);
        result(p, reg(0x61, 6), 0x80000000, UINT32_MAX, 0);
    }
}

void memory(const rd::Profile &p)
{
    const uint32_t base = p.ram.base;
    const uint32_t expected[] = {0xffffff80, 0xffff8180, 0x81808180, 0x80,
                                 0x8180};
    for (unsigned fn = 0; fn < 5; ++fn)
    {
        Case c(p, imm(9, fn, -4), base + 4);
        c.bus.store(base, 4, 0x81808180);
        c.step();
        check(!c.cpu.active && c.cpu.regs[3] == expected[fn],
              "load width or sign extension");
    }
    const uint32_t stored[] = {0xee34, 0x1234, 0xabcd1234};
    for (unsigned fn = 0; fn < 3; ++fn)
    {
        Case c(p, split(11, fn, -4), base + 4, 0xabcd1234);
        c.bus.store(base, 4, 0xeeee);
        c.step();
        check(!c.cpu.active && c.bus.load(base, 4) == stored[fn],
              "store width or offset");
    }
    Case load(p, imm(9, 2, 1), base);
    load.fault(4, base + 1);
    Case store(p, split(11, 1, 1), base, 0xffff);
    store.bus.store(base, 4, 0xabcd1234);
    store.fault(6, base + 1);
    check(store.bus.load(base, 4) == 0xabcd1234, "partial misaligned store");
    store.bus.store(p.rom.base + 4, 4, 123);
    check(store.bus.load(p.rom.base + 4, 4) == split(11, 1, 1), "ROM write");
    check(store.bus.fetch(base) == 0, "instruction fetch outside ROM");
    uint32_t unmapped = base + p.ram.size;
    store.bus.store(unmapped, 4, ~0u);
    check(store.bus.load(unmapped, 4) == 0, "unmapped access");
}

void control(const rd::Profile &p)
{
    const uint32_t start = p.rom.base + 4;
    constexpr bool taken[] = {false, true, true, false, false, true};
    for (unsigned fn = 0; fn < 6; ++fn)
    {
        Case c(p, split(13, fn, -2), -1, 1);
        c.step();
        check(!c.cpu.active && c.cpu.pc == (taken[fn] ? start - 4 : start + 4),
              "branch taken");
        Case reverse(p, split(13, fn, -2), 1, fn < 2 ? 1 : UINT32_MAX);
        reverse.step();
        check(!reverse.cpu.active &&
                  reverse.cpu.pc == (taken[fn] ? start + 4 : start - 4),
              "branch fallthrough");
    }
    Case jal(p, 0xffffe18f);
    jal.step();
    check(jal.cpu.pc == start - 4 && jal.cpu.regs[3] == start + 4, "JAL");
    Case jalr(p, imm(0x11, 0, -4, 1), start);
    jalr.step();
    check(jalr.cpu.pc == start - 4 && jalr.cpu.regs[1] == start + 4,
          "JALR with overlapping link");
    Case bad_jump(p, imm(0x11, 0, 1), start);
    bad_jump.fault(0, start + 1);
    Case bad_branch(p, split(13, 0, 1), 1, 1);
    bad_branch.fault(0, start + 2);
    Case untaken(p, split(13, 0, 1), 1, 2);
    untaken.step();
    check(!untaken.cpu.active && untaken.cpu.pc == start + 4,
          "untaken misaligned target");
    for (uint32_t word :
         {0u, 0x15u, reg(1, 10), imm(3, 1, 0), imm(3, 5, 32), imm(9, 5, 0),
          split(11, 3, 0), split(13, 6, 0), imm(0x11, 1, 0), reg(0x61, 8),
          0x2013u, imm(0x13, 0, 0), imm(0x13, 0, 4, 3, 0), imm(0x13, 1, 0),
          imm(0x13, 1, 2, 0)})
    {
        Case c(p, word);
        c.fault(2, word);
        const auto original = c.cpu.csr;
        c.step();
        check(c.cpu.halted && c.cpu.csr == original,
              "nested fault must preserve first trap");
        c.step();
        check(c.cpu.halted && c.cpu.csr == original, "halt must persist");
    }
    for (unsigned csr = 0; csr < 4; ++csr)
    {
        Case c(p, imm(0x13, 0, csr, 3, 0));
        c.cpu.csr[csr] = 0x1234;
        c.step();
        check(c.cpu.regs[3] == 0x1234 && !c.cpu.active, "CSRR");
    }
    Case vector(p, imm(0x13, 1, 0, 0), 0x1237);
    vector.step();
    check(vector.cpu.csr[0] == 0x1234, "trap vector alignment");
    Case epc(p, imm(0x13, 1, 1, 0), 0x1237);
    epc.step();
    check(epc.cpu.csr[1] == 0x1237, "trap pc low bits");
    Case tret(p, 0x2013);
    tret.cpu.active = true;
    tret.cpu.csr[1] = start + 12;
    tret.step();
    check(!tret.cpu.active && !tret.cpu.halted && tret.cpu.pc == start + 12,
          "trap return");
    Case bad_return(p, 0x2013);
    bad_return.cpu.csr[1] = 3;
    bad_return.cpu.active = true;
    const auto saved = bad_return.cpu.csr;
    bad_return.step();
    check(bad_return.cpu.halted && bad_return.cpu.csr == saved,
          "misaligned trap return");
}

void devices(const rd::Profile &p)
{
    rd::Bus bus(p, {0});
    const auto dma = p.dma.base;
    auto start =
        [&](uint32_t source, uint32_t dest, uint32_t count, unsigned cmd)
    {
        bus.store(dma, 4, source);
        bus.store(dma + 4, 4, dest);
        bus.store(dma + 8, 4, count);
        bus.store(dma + 12, 1, cmd);
        return bus.load(dma + 12, 4);
    };
    const uint32_t last = p.ram.base + p.ram.size - 1;
    check(start(last, p.spi.base, 2, 1) == 4, "DMA crossing top of RAM");
    check(start(last, p.spi.base, 1, 3) == 4, "misaligned pair swap");
    check(start(last, p.uart.base + 4, 1, 1) == 4, "invalid destination");
    check(start(0, 0, 0, 5) == 4 && start(0, 0, 0, 1) == 2,
          "empty DMA descriptor");
    check(start(last, p.spi.base, 1, 1) == 1, "DMA did not start");
    bus.store(dma + 4, 4, 0);
    bus.tick();
    check(bus.load(dma + 4, 4) == p.spi.base && bus.load(dma + 12, 4) == 2 &&
              bus.load(p.spi.base + 4, 4) == 2,
          "DMA done must precede final SPI clock");
    for (unsigned i = 0; i < 16 * p.half_period; ++i)
        bus.tick();
    check(bus.load(p.spi.base + 4, 4) == 1, "SPI failed to drain");
}
} // namespace

int main(int argc, char **argv)
{
    const auto *p = argc == 2 ? rd::find_profile(argv[1]) : nullptr;
    check(p != nullptr, "missing profile");
    check(p->multiply == (p->name != "rd32i-base"), "profile M gate");
    arithmetic(*p);
    memory(*p);
    control(*p);
    if (p->dma.size)
        devices(*p);
}
