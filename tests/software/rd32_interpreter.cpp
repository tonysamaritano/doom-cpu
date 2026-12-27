#include "../rtl/peripheral_test.h"
#include "console_regs.h"
#include "profiles.h"
#include <algorithm>
#include <cstdio>
#include <string>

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
constexpr uint32_t split(unsigned op, unsigned fn, uint32_t offset,
                         unsigned rs1 = 1, unsigned rs2 = 2)
{
    return ((offset & 0xfe0) << 20) | (rs2 << 20) | (rs1 << 15) | (fn << 12) |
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

bool unmapped(const rd::Profile &p, uint32_t address)
{
    return !p.rom.contains(address) && !p.ram.contains(address) &&
           !p.data.contains(address) && !p.uart.contains(address) &&
           !p.spi.contains(address) && !p.dma.contains(address) &&
           !p.texel.contains(address) && !p.scratch.contains(address) &&
           !p.timer.contains(address) && !p.inputs.contains(address);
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
        if (p.features.multiply)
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
            if (p.ram.size >= 4)
                c.bus.store(p.ram.base, 4, 0xfeed);
            c.fault(2, word);
            if (p.ram.size >= 4)
                check(c.bus.load(p.ram.base, 4) == 0xfeed,
                      "disabled M modified SRAM");
        }
    }
    if (p.features.multiply)
    {
        result(p, reg(0x61, 4), 0x80000000, UINT32_MAX, 0x80000000);
        result(p, reg(0x61, 6), 0x80000000, UINT32_MAX, 0);
    }
}

void doom_instructions(const rd::Profile &p)
{
    constexpr uint32_t mul = reg(0x63, 0), div = reg(0x63, 1);
    constexpr uint32_t spot = imm(0x63, 2, 0), lbux = reg(0x63, 3);
    if (p.features.dfix)
    {
        result(p, mul, 0xffffffff, 1, 0xffffffff);
        result(p, mul, 0x80000000, 0x80000000, 0);
        result(p, div, -1, 3, uint32_t(-21845));
        result(p, div, 0, 0, INT32_MAX);
        result(p, div, -1, 0, uint32_t(INT32_MIN));
        result(p, div, 16384, 1, INT32_MAX);
        result(p, div, 16383, 1, 16383u << 16);
        result(p, div, 0x80000000, 0x80000000, 65536);
    }
    else
    {
        Case(p, mul).fault(2, mul);
        Case(p, div).fault(2, div);
    }
    if (p.features.dspot)
        result(p, spot, (9u << 26) | (23u << 10) | 1023u, 0, 23 * 64 + 9);
    else
        Case(p, spot).fault(2, spot);
    if (p.features.dlbux && p.ram.size >= 4)
    {
        Case c(p, lbux, p.ram.base + 6, uint32_t(-3));
        c.bus.store(p.ram.base, 4, 0xfa123456);
        c.step();
        check(!c.cpu.active && c.cpu.regs[3] == 0xfa, "indexed byte load");
    }
    else if (!p.features.dlbux)
        Case(p, lbux).fault(2, lbux);

    for (const uint32_t reserved :
         {reg(0x63, 2), reg(0x63, 4), mul | (1u << 25), lbux & ~1u})
        Case(p, reserved).fault(2, reserved);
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
    check(store.bus.store(p.rom.base + 4, 4, 123) &&
              store.bus.load(p.rom.base + 4, 4) == split(11, 1, 1),
          "ROM write is acknowledged and discarded");
    check(store.bus.fetch(base) == 0, "instruction fetch outside ROM");
    rd::Profile narrow_rom = p;
    narrow_rom.rom.size = 4;
    rd::Bus clipped(narrow_rom, {0, reg(1, 0)});
    check(clipped.fetch(p.rom.base + 4) == 0 &&
              clipped.instruction(p.rom.base + 4).op == rd::Op::Illegal,
          "decoded instruction outside ROM window");
    const uint32_t after_ram = base + p.ram.size;
    if (unmapped(p, after_ram))
    {
        check(!store.bus.load(after_ram, 4), "unmapped bus read");
        for (unsigned fn = 0; fn < 5; ++fn)
        {
            const uint32_t offset = fn == 0 || fn == 3 ? 3 : 0;
            Case(p, imm(9, fn, offset), after_ram).fault(5, after_ram + offset);
        }
        Case(p, imm(9, 2, 0, 0), after_ram).fault(5, after_ram);
        Case(p, imm(9, 2, 1), after_ram).fault(4, after_ram + 1);
        for (unsigned fn = 0; fn < 3; ++fn)
        {
            const uint32_t offset = fn == 0 ? 3 : 0;
            Case c(p, split(11, fn, offset), after_ram, ~0u);
            check(c.bus.store(base, 4, 0xabcd1234), "mapped bus write");
            c.bus.watch_begin = after_ram;
            c.bus.watch_end = uint64_t{after_ram} + 4;
            c.fault(7, after_ram + offset);
            check(c.bus.load(base, 4) == 0xabcd1234 && !c.bus.watch_hit &&
                      !c.bus.yield_requested,
                  "unmapped store changed memory or triggered a watchpoint");
        }
        Case(p, split(11, 2, 1), after_ram).fault(6, after_ram + 1);
        if (p.features.dlbux)
            Case(p, reg(0x63, 3), after_ram + 4, uint32_t(-1))
                .fault(5, after_ram + 3);
    }
}

void texel_device(const rd::Profile &p)
{
    constexpr uint32_t dest = 0x00, count = 0x04, pos = 0x08, step = 0x0c,
                       source = 0x10, span_go = 0x14, column_go = 0x18,
                       status = 0x1c, error = 0x100;
    const uint32_t base = p.texel.base;
    rd::Bus bus(p, {0});
    auto write = [&](uint32_t offset, uint32_t value)
    {
        check(bus.store(base + offset, 4, value), "valid texel register write");
    };
    check((p.texel.size == 32 || p.texel.size == 64) &&
              bus.load(base + status, 4) == 0,
          "texel profile window or reset status");

    const auto *profile_without_texel = rd::find_profile("rd32i-base");
    check(profile_without_texel && !profile_without_texel->texel.size,
          "base profile unexpectedly includes texel device");
    rd::Bus absent(*profile_without_texel, {0});
    check(!absent.load(base + status, 4) &&
              !absent.store(base + span_go, 4, p.ram.base),
          "disabled texel window decoded");

    for (const auto offset :
         {dest, count, pos, step, source, span_go, column_go})
        check(!bus.load(base + offset, 4), "texel write-only register read");
    Case(p, imm(9, 2, 0), base + span_go).fault(5, base + span_go);
    Case(p, imm(9, 0, 0), base + status).fault(5, base + status);
    Case(p, split(11, 1, 0), base + span_go, ~0u).fault(7, base + span_go);
    Case(p, split(11, 2, 0), base + status + 1, ~0u)
        .fault(6, base + status + 1);

    const uint32_t texture = p.ram.base + 0x1000;
    const uint32_t map = p.ram.base + 0x2000;
    bus.store(texture, 4, 0x0302);
    bus.store(map, 4, 0x06040000);
    bus.store(map + 4, 1, 5);
    write(dest, texture + 1);
    write(count, 1);
    write(pos, 0);
    write(step, 1u << 26);
    write(source, texture);

    const auto initial = bus.memory();
    bus.watch_begin = base;
    bus.watch_end = uint64_t{base} + p.texel.size;
    check(!bus.load(base + status, 2) && !bus.load(base + status + 1, 4) &&
              !bus.store(base + pos, 1, ~0u) &&
              !bus.store(base + span_go + 1, 4, map) &&
              !bus.store(base + column_go, 2, map),
          "texel device accepted an invalid width or register offset");
    check(bus.memory() == initial && bus.load(base + status, 4) == 0 &&
              !bus.watch_hit && !bus.yield_requested,
          "faulting texel access changed memory, status or watchpoint");
    bus.watch_end = 0;

    write(span_go, map);
    // Pixel one replaces the texel pixel two must read.
    check(bus.load(texture, 4) == 0x00050402 && bus.load(base + status, 4) == 0,
          "span alias did not observe SRAM writes in pixel order");

    const auto after_span = bus.memory();
    write(count, 0x40000000);
    write(column_go, map);
    check(bus.load(base + status, 4) == error && bus.memory() == after_span,
          "column destination product wrapped before validation");
    write(status, 0x1f);
    check(bus.load(base + status, 4) == error,
          "non-W1C bits cleared texel error");
    write(status, error);

    write(count, 1);
    write(dest, map - 1);
    write(column_go, map);
    check(bus.load(base + status, 4) == error && bus.memory() == after_span,
          "column destination interval overlapped its colormap");
    write(status, error);

    write(count, 0);
    write(dest, texture + 3);
    write(source, p.ram.base + p.ram.size - 4095);
    write(span_go, map);
    check(bus.load(base + status, 4) == error && bus.memory() == after_span,
          "texel GO accepted a source interval beyond SRAM");
    write(source, texture);
    write(span_go, map);
    check(bus.load(texture + 3, 1) == 4 && bus.load(base + status, 4) == error,
          "sticky texel error blocked valid work or cleared on completion");
    write(status, error);
    check(bus.load(base + status, 4) == 0, "texel W1C did not restore idle");
}

// Exercise the binary layout independently of the generated driver constants.
void texel_setup_device(const rd::Profile &p)
{
    rd::Bus bus(p, {0});
    const uint32_t base = p.ram.base;
    const uint32_t setup = p.texel.base;
    const uint32_t source = base + 65536, map = source + 4096;
    const uint32_t lights = map + 256, table = lights + 512;
    const uint32_t descriptor = table + 40960, bounds = descriptor + 64;
    auto issue = [&](uint32_t offset, uint32_t value)
    {
        check(bus.store(setup + offset, 4, value), "TP1 register write fault");
    };
    for (unsigned offset = 32; offset < 64; offset += 4)
        check(!bus.load(setup + offset, 4), "write-only TP1 register");
    check(!bus.store(setup + 60, 4, 0), "reserved TP1 register");
    issue(0x34, source);
    check(bus.load(setup + 28, 4) == 256, "incomplete wall context");
    issue(28, 256);
    bus.store(map, 1, 7);
    bus.store(lights, 4, map);
    const uint32_t wall[] = {base, 100, table, table, 0, 0, 0, lights, 0, 0, 0};
    issue(0x24, 0);
    for (auto word : wall)
        issue(0x28, word);
    issue(0x2c, 12u | (7u << 9) | (9u << 17) | (1u << 25));
    issue(0x30, 1);
    issue(0x34, source);
    check(bus.load(base + 7 * 320 + 12, 1) == 7 &&
              bus.load(base + 9 * 320 + 12, 1) == 7 &&
              bus.load(setup + 28, 4) == 0,
          "staged wall setup");
    const uint32_t plane[] = {base,
                              source,
                              bounds,
                              bounds + 320,
                              317u | (319u << 9),
                              65536,
                              0,
                              0,
                              0,
                              0,
                              0,
                              table,
                              table,
                              table,
                              table,
                              map | 1u};
    for (unsigned i = 0; i < 16; ++i)
        bus.store(descriptor + 4 * i, 4, plane[i]);
    for (unsigned x = 317; x < 320; ++x)
    {
        bus.store(bounds + x, 1, 198);
        bus.store(bounds + 320 + x, 1, x == 318 ? 199 : 198);
    }
    issue(0x38, 1);
    issue(0x20, descriptor);
    check(bus.load(base + 198 * 320 + 317, 1) == 7 &&
              bus.load(base + 198 * 320 + 319, 1) == 7 &&
              bus.load(base + 199 * 320 + 317, 1) == 0 &&
              bus.load(base + 199 * 320 + 318, 1) == 7 &&
              bus.load(base + 199 * 320 + 319, 1) == 0 &&
              bus.load(setup + 28, 4) == 0,
          "visplane span closure at the screen edge");
    bus.store(descriptor + 8, 4, 0xffffff00);
    issue(0x20, descriptor);
    check(bus.load(setup + 28, 4) == 256, "wrapped plane byte-array pointer");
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
          0x2013u, imm(0x13, 0, 0), imm(0x13, 0, 5, 3, 0), imm(0x13, 1, 0),
          imm(0x13, 1, 2, 0), imm(0x13, 1, 5, 0)})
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
    for (unsigned csr = 0; csr <= rd::Cpu::InterruptEnable; ++csr)
    {
        const uint32_t value = csr == rd::Cpu::InterruptEnable ? 1 : 0x1234;
        Case c(p, imm(0x13, 0, csr, 3, 0));
        c.cpu.csr[csr] = value;
        c.step();
        check(c.cpu.regs[3] == value && !c.cpu.active, "CSRR");
    }
    Case vector(p, imm(0x13, 1, 0, 0), 0x1237);
    vector.step();
    check(vector.cpu.csr[0] == 0x1234, "trap vector alignment");
    Case epc(p, imm(0x13, 1, 1, 0), 0x1237);
    epc.step();
    check(epc.cpu.csr[1] == 0x1237, "trap pc low bits");
    Case disable(p, imm(0x13, 1, 4, 0), 0xfffffffe);
    disable.cpu.csr[rd::Cpu::InterruptEnable] = 1;
    disable.step();
    check(disable.cpu.csr[rd::Cpu::InterruptEnable] == 0,
          "interrupt enable ignores high bits");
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

void cpu_data_and_uart_input()
{
    rd::Profile profile{};
    profile.ram = {0x100, 8};
    profile.data = {0x200, 8};
    profile.uart = {0x300, 8};
    profile.dma = {0x400, 32};
    rd::Bus bus(profile, {});
    check(bus.store(0x204, 4, 0x87654321) && bus.store(0x206, 2, 0xabcd) &&
              bus.load(0x204, 4) == 0xabcd4321 && bus.load(0x207, 1) == 0xab &&
              bus.load(0x104, 4) == 0 && !bus.load(0x208, 1) &&
              !bus.store(0x1ff, 1, 0),
          "separate CPU RAM, byte lanes and bounds");
    bus.store(0x400, 4, profile.data.base);
    bus.store(0x404, 4, profile.uart.base);
    bus.store(0x408, 4, 1);
    bus.store(0x40c, 1, 1);
    check(bus.load(0x40c, 4) == 4, "DMA accepted CPU-only memory");

    constexpr std::array<uint8_t, 2> input{0, 0xff};
    bus.uart_input = input;
    check(bus.load(0x304, 1) == 3 && bus.load(0x304, 4) == 3 &&
              bus.load(0x301, 1) == 0 && bus.uart_input.size() == 2,
          "UART status and non-data lanes must not consume input");
    check(bus.load(0x300, 1) == 0 && bus.load(0x304, 1) == 3 &&
              bus.load(0x300, 4) == 0xff && bus.load(0x304, 1) == 1 &&
              bus.load(0x300, 1) == 0 && bus.uart_input.empty(),
          "UART input ordering and empty state");
}

void devices(const rd::Profile &p)
{
    rd::Bus bus(p, {0});
    const auto dma = p.dma.base;
    const auto spi = p.spi.base;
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
    check(bus.interrupt_pending(), "DMA error raises interrupt");
    bus.store(dma + 12, 4, 0x12340004);
    check(bus.load(dma + 12, 4) == 0 && !bus.interrupt_pending(),
          "DMA acknowledgement clears error using command low byte");
    check(start(last, p.spi.base, 1, 3) == 4, "misaligned pair swap");
    check(start(last, p.uart.base + IRQ_UART_STATUS, 1, 1) == 4,
          "invalid destination");
    check(start(0, 0, 0, 5) == 4 && start(0, 0, 0, 1) == 2,
          "empty DMA descriptor");
    bus.store(dma, 4, 0x65432100);
    bus.store(dma + 2, 2, 0xdead);
    check(bus.load(dma + 1, 1) == 0x21 && bus.load(dma + 2, 2) == 0x6543,
          "DMA descriptor subword lanes");
    bus.store(dma + 13, 1, 1);
    check(bus.load(dma + 12, 4) == 2, "DMA command requires lane zero");
    bus.store(dma + 13, 1, 4);
    bus.store(dma + 12, 1, 6);
    check(bus.load(dma + 12, 4) == 2 && bus.interrupt_pending(),
          "DMA acknowledgement requires lane zero and command 4");
    bus.store(dma + 12, 1, 4);
    check(bus.load(dma + 12, 4) == 0 && !bus.interrupt_pending(),
          "DMA acknowledgement clears done");
    bus.store(spi + 9, 1, 3);
    bus.store(spi + 2, 2, 0xfeff);
    bus.store(spi + 12, 4, -1);
    check(bus.load(spi + 8, 4) == 0 && bus.load(spi + 4, 4) == 1 &&
              bus.load(spi + 5, 1) == 0 && bus.load(spi + 12, 4) == 0,
          "SPI ignores upper lanes and reserved register");
    check(start(last, p.spi.base, 1, 1) == 1, "DMA did not start");
    bus.store(dma + 4, 4, 0);
    bus.tick();
    bus.store(dma + 12, 1, 4);
    bus.tick();
    check(bus.load(dma + 4, 4) == p.spi.base && bus.load(dma + 12, 4) == 2 &&
              bus.interrupt_pending() && bus.load(p.spi.base + 4, 4) == 2,
          "DMA completion wins over busy acknowledgement before SPI drains");
    for (unsigned i = 0; i < 16 * p.half_period; ++i)
        bus.tick();
    check(bus.load(p.spi.base + 4, 4) == 1, "SPI failed to drain");
}

void serial_arbitration(const rd::Profile &p)
{
    const auto uart = p.uart.base;
    const auto spi = p.spi.base;
    const auto dma = p.dma.base;
    const auto ram = p.ram.base;
    const uint64_t uart_byte_ticks = uint64_t{10} * p.clocks_per_bit;
    const uint64_t spi_byte_ticks = uint64_t{16} * p.half_period;
    for (const uint32_t dest : {uart, spi})
    {
        rd::Bus bus(p, {0});
        std::string output;
        bus.uart_output = [&](uint8_t byte)
        {
            output += char(byte);
        };
        bus.store(uart, 1, 'A');
        bus.store(uart, 1, 'X');
        bus.store(uart + 1, 1, 'Z');
        const uint32_t after_uart = uart + p.uart.size;
        if (unmapped(p, after_uart))
            check(!bus.store(after_uart, 1, 'Z'), "unmapped UART bus write");
        check(bus.load(uart + 4, 4) == 0 && output.empty(),
              "UART ignores upper lanes and preserves queued output");
        bus.store(spi, 1, 0x67);
        bus.store(ram, 4, 0x4442); // 'B', 'D'
        bus.store(dma, 4, ram);
        bus.store(dma + 4, 4, dest);
        bus.store(dma + 8, 4, 2);
        bus.store(dma + 12, 1, 1);
        bus.tick();
        bus.tick();
        check(bus.load(dma + 8, 4) == 2 && output.empty(),
              "DMA register reads bypass stalled serial arbitration");
        // The entire aligned word has been read before DMA waits on TX.
        bus.store(ram, 4, 0x5a59);
        if (dest == uart)
        {
            check(bus.load(spi + 8, 4) == 0 && output == "A" &&
                      bus.load(dma + 8, 4) == 1,
                  "CPU SPI read waits behind a stalled DMA UART write");
            bus.store(uart, 1, 'C');
        }
        else
        {
            bus.store(uart, 1, 'C');
            const char *completed_uart =
                spi_byte_ticks >= 2 * uart_byte_ticks ? "AX" : "A";
            check(output == completed_uart && bus.load(dma + 8, 4) == 1,
                  "Stalled DMA SPI byte precedes CPU UART write, which then "
                  "owns the bus while UART is busy");
        }
        for (uint64_t i = 0; i < 6 * uart_byte_ticks + 2 * spi_byte_ticks; ++i)
            bus.tick();
        check(bus.load(dma + 12, 4) == 2 &&
                  output == (dest == uart ? "AXBDC" : "AXC") &&
                  bus.load(spi, 4) == 0 && bus.load(spi + 4, 4) == 1,
              "DMA and CPU serial bytes survive shared-port backpressure");
    }
}

void completion_wait(const rd::Profile &p)
{
    const auto dma = p.dma.base;
    const auto uart = p.uart.base;
    const auto spi = p.spi.base;
    const auto wait = dma + 16;
    const auto status = dma + 12;
    const uint64_t drain_ticks =
        uint64_t{60} * p.clocks_per_bit + uint64_t{96} * p.half_period;
    auto start = [&](rd::Bus &bus, uint32_t dest)
    {
        bus.store(p.ram.base, 4, 0x44434241); // 'A', 'B', 'C', 'D'
        bus.store(dma, 4, p.ram.base);
        bus.store(dma + 4, 4, dest);
        bus.store(dma + 8, 4, 4);
        bus.store(status, 1, 1);
    };
    for (const uint32_t dest : {uart, spi})
    {
        rd::Bus blocking(p, {0}), clocked(p, {0});
        std::string blocked_output, clocked_output;
        blocking.uart_output = [&](uint8_t byte)
        {
            blocked_output += char(byte);
        };
        clocked.uart_output = [&](uint8_t byte)
        {
            clocked_output += char(byte);
        };
        check(blocking.load(wait, 4) == 0, "DMA WAIT while idle");
        blocking.store(status, 1, 5);
        check(blocking.load(wait, 4) == 4 && blocking.interrupt_pending(),
              "DMA WAIT returns sticky error immediately");
        for (auto *bus : {&blocking, &clocked})
        {
            bus->store(uart, 1, 'X');
            bus->store(uart, 1, 'Y');
            bus->store(spi, 1, 0x67);
            start(*bus, dest);
        }
        check(blocking.load(wait, 2) == 0 && blocking.load(wait + 1, 1) == 0 &&
                  blocking.load(wait + 4, 4) == 0 &&
                  blocking.load(status, 4) == 1 && blocked_output.empty(),
              "partial WAIT and reserved reads return immediately while busy");
        for (uint64_t i = 0; i < drain_ticks && clocked.load(status, 4) == 1;
             ++i)
            clocked.tick();
        check(blocking.load(wait, 4) == 2 && clocked.load(status, 4) == 2 &&
                  blocking.load(dma + 8, 4) == 0 &&
                  blocking.load(status, 4) == 2 &&
                  blocking.interrupt_pending() &&
                  blocked_output == clocked_output,
              "DMA WAIT advances both serial devices through DMA completion");
        if (dest == spi)
            check(blocking.load(spi + 4, 4) == 2,
                  "DMA WAIT returns before the final SPI byte finishes");
        for (uint64_t i = 0; i < drain_ticks; ++i)
        {
            blocking.tick();
            clocked.tick();
            check(blocked_output == clocked_output &&
                      blocking.load(spi + 4, 4) == clocked.load(spi + 4, 4),
                  "DMA WAIT preserves serial timing after DMA completion");
        }
        check(blocked_output == (dest == uart ? "XYABCD" : "XY"),
              "serial output drains after DMA WAIT");
    }

    if (p.rom.size < 16)
        return;
    using enum rd::Cpu::Csr;
    rd::Bus bus(p, {imm(9, 2, 16), imm(3, 0, 1, 5, 5), split(11, 0, 12),
                    0x2013}); // lw WAIT, addi, sb ACK, tret
    rd::Cpu cpu(p.rom.base);
    cpu.regs[1] = dma;
    cpu.regs[2] = 4;
    cpu.csr[InterruptEnable] = 1;
    cpu.csr[TrapVector] = p.rom.base + 8;
    start(bus, spi);
    cpu.step(bus);
    check(cpu.regs[3] == 2 && cpu.pc == p.rom.base + 4 && !cpu.active &&
              bus.interrupt_pending(),
          "interrupted DMA WAIT retires with the final result");
    cpu.step(bus);
    check(cpu.active && cpu.csr[TrapCause] == 0x8000000b &&
              cpu.csr[TrapPc] == p.rom.base + 4 && cpu.regs[5] == 0,
          "DMA WAIT interrupt saves the instruction following the load");
    check(cpu.run(bus, 3) == 3 && cpu.regs[5] == 1 && !cpu.active &&
              !cpu.halted && !bus.interrupt_pending(),
          "DMA WAIT handler can acknowledge and return");
}

void register_aliases(rd::Profile p)
{
    p.rom = {0, 64};
    p.ram = {0x10000000, 64};
    p.uart = {0x50000000, 16};
    p.spi = {0x50000040, 32};
    p.dma = {0x50000080, 64};
    const auto uart = p.uart.base;
    const auto spi = p.spi.base;
    const auto dma = p.dma.base;
    rd::Bus bus(p, {0});
    std::string output;
    bus.uart_output = [&](uint8_t byte)
    {
        output += char(byte);
    };
    bus.store(uart + 8, 1, 'A');
    check(!bus.store(uart + 16, 1, 'X'), "store beyond UART window");
    check(bus.load(uart + 12, 4) == 1 && !bus.load(uart + 20, 4),
          "UART register alias must stay within window");
    bus.store(spi + 24, 1, 2);
    check(!bus.store(spi + 40, 1, 3), "store beyond SPI window");
    bus.store(spi + 16, 1, 0x67);
    check(bus.load(spi + 8, 4) == 2 && bus.load(spi + 24, 4) == 2 &&
              bus.load(spi + 20, 4) == 2 && !bus.load(spi + 40, 4),
          "SPI register aliases must stay within window");
    bus.store(dma + 32, 4, p.ram.base);
    check(!bus.store(dma + 64, 4, 0), "store beyond DMA window");
    bus.store(dma + 36, 4, spi + 16);
    bus.store(dma + 40, 4, 2);
    bus.store(dma + 16, 4, 0);
    bus.store(dma + 20, 4, 0);
    bus.store(dma + 28, 1, 1);
    check(bus.load(dma, 4) == p.ram.base && bus.load(dma + 16, 4) == 0 &&
              bus.load(dma + 4, 4) == spi + 16 && !bus.load(dma + 64, 4) &&
              bus.load(dma + 28, 4) == 0 && bus.load(dma + 12, 4) == 0,
          "DMA WAIT and reserved writes leave the descriptor unchanged");
    bus.store(dma + 44, 1, 1);
    check(bus.load(dma + 12, 4) == 4, "DMA TX destination is exact");
    bus.store(dma + 36, 4, spi);
    bus.store(dma + 44, 1, 1);
    check(bus.load(dma + 12, 4) == 1, "DMA aliased command starts transfer");
    check(bus.load(dma + 48, 4) == 2, "DMA aliased WAIT sees completion");
    for (unsigned i = 0; i < 20 * p.clocks_per_bit + 64 * p.half_period; ++i)
        bus.tick();
    check(output == "A" && bus.load(dma + 44, 4) == 2,
          "aliased UART and DMA writes complete");
}

void interrupts(const rd::Profile &p)
{
    using enum rd::Cpu::Csr;
    const auto start = p.rom.base;
    const auto dma = p.dma.base;
    const std::vector<uint32_t> image = {
        imm(0x13, 0, 4, 3, 0), // csrr r3, interrupt_enable
        imm(3, 0, 1, 5, 5),    // addi r5, r5, 1
        imm(0x13, 1, 4, 0, 8), // csrw interrupt_enable, r8
        imm(3, 0, 1, 5, 5),    // addi r5, r5, 1
        imm(0x13, 0, 4, 3, 0), // csrr r3, interrupt_enable
        0x0f,                  // jal r0, 0
        split(11, 0, 12),      // sb r2, 12(r1)
        imm(3, 0, 4, 2, 2),    // addi r2, r2, 4
        0x2013                 // tret
    };
    for (unsigned command : {1u, 5u})
    {
        rd::Bus bus(p, image);
        rd::Cpu cpu(start);
        cpu.regs[1] = dma;
        cpu.regs[8] = UINT32_MAX;
        cpu.csr[TrapVector] = start + 24;
        bus.store(dma + 12, 1, command);

        check(cpu.run(bus, 3) == 3 && cpu.pc == start + 12 && !cpu.active &&
                  cpu.regs[3] == 0 && cpu.regs[5] == 1 &&
                  cpu.csr[InterruptEnable] == 1,
              "pending DMA is masked until interrupt enable commits");
        for (unsigned entry = 0; entry < 2; ++entry)
        {
            cpu.step(bus);
            check(cpu.active && !cpu.halted && cpu.pc == start + 24 &&
                      cpu.csr[TrapPc] == start + 12 &&
                      cpu.csr[TrapCause] == 0x8000000b &&
                      cpu.csr[TrapValue] == 0 && cpu.regs[5] == 1,
                  "DMA interrupt saves the next architectural PC");
            check(cpu.run(bus, 3) == 3 && !cpu.active && !cpu.halted &&
                      cpu.pc == start + 12 && cpu.regs[2] == (entry + 1) * 4 &&
                      bus.interrupt_pending() == (entry == 0),
                  "handler runs with IRQ masked until return and acknowledges "
                  "on the second entry");
        }
        check(cpu.run(bus, 2) == 2 && !cpu.active && cpu.regs[3] == 1 &&
                  cpu.regs[5] == 2,
              "acknowledged IRQ resumes instruction with enable preserved");
    }

    constexpr auto ack = split(11, 0, 12); // sb r2, 12(r1)
    rd::Bus bus(p, {ack, ack});
    rd::Cpu cpu(start);
    cpu.regs[1] = dma;
    cpu.regs[2] = 4;
    bus.store(dma, 4, p.ram.base);
    bus.store(dma + 4, 4, p.spi.base);
    bus.store(dma + 8, 4, 1);
    bus.store(dma + 12, 1, 1);
    bus.tick();
    cpu.step(bus);
    check(bus.load(dma + 12, 4) == 2 && bus.interrupt_pending(),
          "DMA completion wins over a CPU acknowledgement on the same tick");
    cpu.step(bus);
    check(bus.load(dma + 12, 4) == 0 && !bus.interrupt_pending(),
          "CPU can acknowledge DMA on the next tick");
}

// Run the same polling program with and without skipping. Compare at arbitrary
// instruction boundaries, including while the last SPI byte is shifting.
void poll_equivalence(const rd::Profile &p, unsigned count, unsigned budget,
                      bool uart_pending, bool irq_enabled)
{
    const std::vector<uint32_t> image = {
        imm(9, 2, 12, 1, 4),    // lw r1, 12(r4)
        split(13, 0, -2),       // beq r1, r2, -4
        0x0f,                   // jal r0, 0
        split(11, 0, 12, 4, 3), // sb r3, 12(r4)
        0x2013                  // tret
    };
    rd::Bus fast(p, image), reference(p, image);
    rd::Cpu a(p.rom.base), b(p.rom.base);
    a.regs[2] = b.regs[2] = 1;
    a.regs[3] = b.regs[3] = 4;
    a.regs[4] = b.regs[4] = p.dma.base;
    a.csr[rd::Cpu::TrapVector] = b.csr[rd::Cpu::TrapVector] = p.rom.base + 12;
    a.csr[rd::Cpu::InterruptEnable] = b.csr[rd::Cpu::InterruptEnable] =
        irq_enabled;
    std::string fast_uart, reference_uart;
    fast.uart_output = [&](uint8_t byte)
    {
        fast_uart += static_cast<char>(byte);
        fast.yield_requested = true;
    };
    reference.uart_output = [&](uint8_t byte)
    {
        reference_uart += static_cast<char>(byte);
        reference.yield_requested = true;
    };
    for (auto *bus : {&fast, &reference})
    {
        if (uart_pending)
            bus->store(p.uart.base, 1, 0x52);
        bus->store(p.dma.base, 4, p.ram.base);
        bus->store(p.dma.base + 4, 4, p.spi.base);
        bus->store(p.dma.base + 8, 4, count);
        bus->store(p.dma.base + 12, 1, 1);
    }
    const unsigned end = 16 * p.half_period * count + 32;
    for (unsigned elapsed = 0; elapsed < end;)
    {
        const unsigned batch = std::min(budget, end - elapsed);
        const auto steps = a.run(fast, batch);
        unsigned expected = 0;
        reference.yield_requested = false;
        do
        {
            b.step(reference);
            ++expected;
        } while (expected < batch && !reference.yield_requested);
        check(steps == expected && a.pc == b.pc && a.regs == b.regs &&
                  a.csr == b.csr && a.active == b.active &&
                  a.halted == b.halted && fast_uart == reference_uart,
              "poll batching changed CPU state or UART yield boundary");
        for (uint32_t address : {p.dma.base, p.dma.base + 8, p.dma.base + 12})
            check(fast.load(address, 4) == reference.load(address, 4),
                  "poll batching changed DMA/SPI progress");
        elapsed += steps;
    }
    check(fast.load(p.spi.base + 4, 4) == 1 &&
              reference.load(p.spi.base + 4, 4) == 1,
          "poll batching did not drain SPI");
    check(a.csr[rd::Cpu::TrapCause] == (irq_enabled ? 0x8000000bu : 0u) &&
              !a.active && !a.halted &&
              fast.interrupt_pending() == !irq_enabled,
          "polling with IRQ enabled enters and returns from the DMA handler");
}

void input_register(rd::Window inputs, rd::Window timer)
{
    rd::Profile p{};
    p.inputs = inputs;
    p.timer = timer;
    p.spi = {0x100, 16};
    p.half_period = 1u << 28;
    rd::Bus bus(p, {});
    const auto base = inputs.base;
    check(inputs.size == 4 && bus.load(base, 4) == 0, "input reset");
    bus.watch_begin = base;
    bus.watch_end = base + inputs.size;
    for (unsigned width : {1u, 2u, 4u})
        for (unsigned offset = 0; offset < 4; offset += width)
        {
            check(!bus.store(base + offset, width, 0) && !bus.watch_hit,
                  "input store committed");
            if (width < 4)
                check(!bus.load(base + offset, width), "partial input read");
        }
    // Match input_phase.sv. Bit 8 is held from reset and the low byte
    // identifies each rising edge. COUNT measures completed edges.
    bus.input_pins = [](uint64_t edge) -> uint32_t
    {
        if (edge == (1ull << 32) + 9)
            return 0x155;
        return edge < 10 ? 0xffffff00u | (edge & 0xff) : 0u;
    };
    for (uint32_t count = 0; count < 10; ++count)
    {
        const uint32_t expected = count < 2 ? 0 : 0x100 | (count - 1);
        check(bus.load(timer.base, 4) == count && bus.load(base, 4) == expected,
              "input phase relative to COUNT");
        bus.tick();
    }
    check(bus.store(p.spi.base, 1, 0) && bus.store(p.spi.base, 1, 0) &&
              bus.load(base, 4) == 0x155,
          "input sampling across a blocking device and clock rollover");
    bus.tick();
    check(bus.load(base, 4) == 0, "one-edge input pulse did not end");
}

void timer_registers(rd::Window timer)
{
    rd::Profile p{};
    p.timer = timer;
    p.rom = {0, 8};
    p.spi = {0x100, 16};
    p.half_period = 1u << 28; // One blocked byte advances exactly 2^32 ticks.
    const auto t = timer.base;
    rd::Bus bus(p, {0x0f, 0x2013}); // jal r0, 0 and tret
    rd::Cpu cpu(0);
    cpu.csr[rd::Cpu::TrapVector] = 4;
    cpu.csr[rd::Cpu::InterruptEnable] = 1;
    check(bus.load(t, 4) == 0 && bus.load(t + 4, 4) == 0 &&
              bus.load(t + 16, 4) == 0 && bus.load(t + 20, 4) == 0,
          "timer reset");
    bus.watch_begin = t;
    bus.watch_end = t + timer.size;
    check(!bus.store(t, 4, 1) && !bus.store(t + 12, 2, 1) &&
              !bus.store(t + 24, 4, 1) && !bus.watch_hit && !bus.load(t, 1) &&
              !bus.load(t + 12, 4),
          "illegal timer accesses");
    bus.watch_end = 0;
    check(bus.store(t + 8, 4, 5) && bus.store(t + 12, 4, 0) &&
              bus.store(t + 8, 4, 0),
          "timer stage and commit");
    check(cpu.run(bus, 5) == 5 && bus.load(t, 4) == 5 &&
              bus.load(t + 16, 4) == 0,
          "idle clock or uncommitted low half changed the deadline");
    cpu.step(bus);
    check(bus.load(t + 16, 4) == 1 && !bus.interrupt_pending() &&
              bus.store(t + 20, 4, UINT32_MAX) && bus.load(t + 20, 4) == 15 &&
              bus.interrupt_pending(),
          "raw pending and masked delivery");
    cpu.step(bus);
    check(cpu.active && cpu.pc == 4 && cpu.csr[rd::Cpu::TrapPc] == 0 &&
              cpu.csr[rd::Cpu::TrapCause] == 0x8000000bu,
          "idle spin loop did not take the timer interrupt");
    check(bus.store(t + 12, 4, 1) && !bus.interrupt_pending(),
          "high half acknowledges old interrupt");
    cpu.step(bus);
    check(!cpu.active && cpu.pc == 0 && !bus.interrupt_pending(),
          "high deadline truncated on return");
    check(bus.store(p.spi.base, 1, 0) && bus.store(p.spi.base, 1, 0) &&
              bus.load(t, 4) == 8 && bus.load(t + 4, 4) == 1 &&
              bus.interrupt_pending(),
          "deadline across blocking I/O and COUNT rollover");
    check(bus.store(t + 12, 4, 0) && !bus.interrupt_pending(),
          "past deadline fires only on the next tick");
    cpu.step(bus);
    check(cpu.active && bus.interrupt_pending(), "past deadline lost");
}

void uart_arrivals(rd::Window timer)
{
    rd::Profile p{};
    p.timer = timer;
    p.uart = {0x100, 8};
    p.clocks_per_bit = 4;
    p.uart_rx_depth = 2;
    p.spi = {0x200, 16};
    p.half_period = 6;
    rd::Bus bus(p, {});
    const auto data = p.uart.base, status = data + IRQ_UART_STATUS;
    const auto pending = timer.base + 16;
    check(bus.load(pending, 4) == 4 && !bus.interrupt_pending(),
          "idle TX must be visible but masked");
    bus.store(timer.base + 20, 4, 2);
    bus.schedule_uart("A", 1);
    bus.begin_cpu_step();
    check(bus.load(data, 1) == 0, "empty read consumed arriving byte");
    bus.end_cpu_step();
    check(bus.load(pending, 4) == 6 && bus.interrupt_pending(),
          "RX level missing");
    bus.schedule_uart("B", 1);
    bus.tick();
    bus.schedule_uart("C", 1);
    bus.begin_cpu_step();
    check(bus.load(data, 1) == 'A', "coincident read changed the oldest byte");
    bus.end_cpu_step();
    check(bus.load(status, 1) == (IRQ_UART_TX_READY | IRQ_UART_RX_VALID),
          "full pop and arrival lost a byte");
    bus.store(timer.base + 20, 4, 8);
    bus.schedule_uart("D", 1);
    bus.begin_cpu_step();
    bus.store(status, 1, IRQ_UART_OVERRUN);
    bus.end_cpu_step();
    check(bus.load(status, 4) ==
                  (IRQ_UART_TX_READY | IRQ_UART_RX_VALID | IRQ_UART_OVERRUN) &&
              bus.load(pending, 4) == 14 && bus.interrupt_pending(),
          "overrun lost to concurrent clear");
    bus.schedule_uart("?", 1, true);
    bus.begin_cpu_step();
    bus.store(status, 1, IRQ_UART_FRAMING);
    bus.end_cpu_step();
    bus.store(status + 1, 1, IRQ_UART_OVERRUN | IRQ_UART_FRAMING);
    check(bus.load(status, 1) == (IRQ_UART_TX_READY | IRQ_UART_RX_VALID |
                                  IRQ_UART_OVERRUN | IRQ_UART_FRAMING),
          "framing or inactive clear lane");
    bus.store(status, 1, IRQ_UART_OVERRUN);
    check(bus.load(status, 1) ==
                  (IRQ_UART_TX_READY | IRQ_UART_RX_VALID | IRQ_UART_FRAMING) &&
              bus.interrupt_pending(),
          "clearing overrun also cleared framing");
    bus.store(status, 4, IRQ_UART_FRAMING);
    check(!bus.interrupt_pending() && bus.load(data, 1) == 'B' &&
              bus.load(data, 1) == 'C' && bus.load(pending, 4) == 4,
          "queue order after an error");
    // The last of three arrivals coincides with the end of a 96-tick
    // blocked SPI write. The direct bus call must complete that edge.
    bus.schedule_uart("XYZ", 16);
    bus.store(p.spi.base, 1, 0);
    bus.store(p.spi.base, 1, 0);
    check(!bus.receiving_uart() &&
              bus.load(status, 1) ==
                  (IRQ_UART_TX_READY | IRQ_UART_RX_VALID | IRQ_UART_OVERRUN) &&
              bus.load(data, 1) == 'X' && bus.load(data, 1) == 'Y',
          "RX stalled during blocking serial access");
}

void uart_batches(rd::Window timer)
{
    rd::Profile p{};
    p.timer = timer;
    p.uart = {0x100, 8};
    p.clocks_per_bit = 4;
    p.uart_rx_depth = 4;
    p.uart_rx_trigger = 3;
    p.spi = {0x200, 16};
    p.half_period = 6;
    rd::Bus bus(p, {});
    const auto data = p.uart.base, status = data + IRQ_UART_STATUS;
    bus.store(timer.base + 20, 4, 2);
    auto quiet = [&](unsigned ticks)
    {
        while (ticks--)
        {
            bus.tick();
            check(!bus.interrupt_pending(), "early RX batch");
        }
    };

    bus.schedule_uart("ABC", 1);
    quiet(1);
    check(bus.load(status, 1) == (IRQ_UART_TX_READY | IRQ_UART_RX_VALID),
          "batching hid raw RX status");
    quiet(79);
    bus.tick();
    check(bus.interrupt_pending() && bus.load(data, 1) == 'A' &&
              !bus.interrupt_pending(),
          "RX threshold or partial drain");
    quiet(79);
    bus.tick();
    check(bus.interrupt_pending() && bus.load(data, 1) == 'B' &&
              bus.interrupt_pending() && bus.load(data, 1) == 'C' &&
              !bus.interrupt_pending(),
          "RX timeout did not persist through drain");

    // A good arrival on the timeout edge reloads the timer. A bad stop
    // reports a framing error but cannot postpone the pending bytes.
    bus.schedule_uart("D", 1);
    quiet(1);
    bus.schedule_uart("E", 80);
    quiet(79);
    bus.begin_cpu_step();
    check(!bus.interrupt_pending(),
          "timeout observed before the sampling edge");
    bus.end_cpu_step();
    check(!bus.interrupt_pending(), "coincident arrival lost to timeout");
    bus.schedule_uart("?", 40, true);
    quiet(79);
    bus.tick();
    check(bus.interrupt_pending() &&
              bus.load(status, 1) ==
                  (IRQ_UART_TX_READY | IRQ_UART_RX_VALID | IRQ_UART_FRAMING) &&
              bus.load(data, 1) == 'D' && bus.load(data, 1) == 'E',
          "framing error delayed RX service");

    // The fifth byte arrives 40 clocks after the last stored byte and
    // overruns the FIFO. Draining below the trigger leaves 40 of 80
    // timeout clocks, even if software clears the sticky flag.
    bus.store(status, 1, IRQ_UART_FRAMING);
    bus.schedule_uart("FGHIJ", 1);
    for (unsigned i = 0; i < 1 + 4 * 40; ++i)
        bus.tick();
    check(bus.load(status, 1) ==
                  (IRQ_UART_TX_READY | IRQ_UART_RX_VALID | IRQ_UART_OVERRUN) &&
              bus.interrupt_pending() && bus.load(data, 1) == 'F' &&
              bus.load(data, 1) == 'G' && !bus.interrupt_pending(),
          "RX overrun or partial drain");
    bus.store(status, 1, IRQ_UART_OVERRUN);
    quiet(39);
    bus.tick();
    check(bus.interrupt_pending() && bus.load(data, 1) == 'H' &&
              bus.load(data, 1) == 'I' && !bus.interrupt_pending() &&
              bus.load(status, 1) == IRQ_UART_TX_READY,
          "overrun delayed RX timeout");

    // A blocking write skips 96 ticks. The byte arrived at tick 16.
    bus.schedule_uart("X", 16);
    bus.store(p.spi.base, 1, 0);
    bus.store(p.spi.base, 1, 0);
    check(bus.interrupt_pending() && bus.load(data, 1) == 'X',
          "RX quiet time started at the end of a stalled access");
}

void uart_transmit_queue(rd::Window timer)
{
    rd::Profile p{};
    p.timer = timer;
    p.uart = {0x100, 8};
    p.clocks_per_bit = 4;
    p.uart_rx_depth = 2;
    p.uart_tx_depth = 4;
    p.uart_tx_trigger = 1;
    rd::Bus bus(p, {});
    std::string output;
    bus.uart_output = [&](uint8_t byte)
    {
        output.push_back(byte);
    };
    const auto data = p.uart.base, status = data + IRQ_UART_STATUS;
    bus.store(timer.base + 20, 4, 4);
    check(bus.load(status, 1) == (IRQ_UART_TX_READY | IRQ_UART_TX_IDLE) &&
              bus.interrupt_pending(),
          "TX did not start idle");
    bus.store(data, 1, 'A');
    check(bus.load(status, 1) == IRQ_UART_TX_READY && bus.interrupt_pending(),
          "first TX write did not clear idle");
    bus.store(data, 1, 'B');
    check(bus.load(status, 1) == IRQ_UART_TX_READY && !bus.interrupt_pending(),
          "TX space incorrectly raised interrupt");
    bus.store(data, 1, 'C');
    bus.store(data, 1, 'D');
    check(bus.load(status, 1) == 0 && bus.load(timer.base, 4) == 0,
          "TX capacity before first transfer");
    bus.tick();
    check(bus.load(status, 1) == IRQ_UART_TX_READY, "first shifter load");
    bus.store(data, 1, 'E');
    bus.schedule_uart("?", 40);
    bus.store(data, 1, 'F');
    // A ends on clock 41. B enters the shifter on clock 42, freeing
    // the slot for F. RX kept running while the store was stalled.
    check(bus.load(timer.base, 4) == 42 && output == "A" &&
              bus.load(status, 1) == IRQ_UART_RX_VALID &&
              bus.load(data, 1) == '?',
          "full TX wait, transfer or concurrent RX");
    for (unsigned tick = 43; tick <= 246; ++tick)
    {
        bus.tick();
        unsigned expected = (tick >= 83 ? IRQ_UART_TX_READY : 0) |
                            (tick == 246 ? IRQ_UART_TX_IDLE : 0);
        check(bus.load(status, 1) == expected &&
                  bus.interrupt_pending() == (tick >= 165) &&
                  output.size() == tick / 41,
              "TX queue boundary");
    }
    check(output == "ABCDEF", "TX queue order");
}

void interrupt_poll_equivalence(rd::Window timer)
{
    // The console has no DMA. Combine devices to exercise the fast path
    // with a deadline on each load and branch in a long BUSY stretch.
    rd::Profile p{};
    p.timer = timer;
    p.rom = {0, 16};
    p.ram = {0x100, 32};
    p.dma = {0x200, 32};
    p.spi = {0x300, 16};
    p.half_period = 1;
    p.uart = {0x400, 8};
    p.uart_rx_depth = 1;
    p.clocks_per_bit = 4;
    const std::vector<uint32_t> image = {
        imm(9, 2, 12, 1, 4), // lw r1, 12(r4)
        split(13, 0, -2),    // beq r1, r2, -4
        0x0f,                // jal r0, 0
        0x0f                 // Stay in the handler to observe late entry.
    };
    auto compare = [&](unsigned deadline, unsigned sources, unsigned enabled,
                       unsigned extra = 0, unsigned arrival = 0)
    {
        rd::Bus fast(p, image), reference(p, image);
        rd::Cpu a(0);
        a.regs[2] = 1;
        a.regs[4] = p.dma.base;
        a.csr[rd::Cpu::TrapVector] = 12;
        a.csr[rd::Cpu::InterruptEnable] = 1;
        auto b = a;
        for (auto *bus : {&fast, &reference})
        {
            bus->store(p.dma.base, 4, p.ram.base);
            bus->store(p.dma.base + 4, 4, p.spi.base);
            bus->store(p.dma.base + 8, 4, 25);
            bus->store(p.dma.base + 12, 1, 1);
            if (sources & 1)
            {
                bus->store(timer.base + 8, 4, deadline);
                bus->store(timer.base + 12, 4, 0);
            }
            if (sources & 4)
            {
                bus->store(p.uart.base, 1, 'A');
                bus->store(p.uart.base, 1, 'B');
            }
            if (sources & (2 | 8))
                bus->schedule_uart("ZY", arrival ? arrival : deadline,
                                   sources & 8);
            bus->store(timer.base + 20, 4, enabled);
        }
        const unsigned steps = deadline + 1 + extra;
        for (unsigned i = 0; i < steps; ++i)
        {
            b.step(reference);
            check(b.active == (i >= deadline),
                  "single-step interrupt boundary");
        }
        check(a.run(fast, steps) == steps && a.active && !a.halted &&
                  a.pc == b.pc && a.regs == b.regs && a.csr == b.csr &&
                  a.csr[rd::Cpu::TrapCause] == 0x8000000bu &&
                  fast.load(p.dma.base + 12, 4) == 1 &&
                  fast.load(timer.base + 16, 4) == (sources | 4u) &&
                  fast.load(timer.base + 16, 4) ==
                      reference.load(timer.base + 16, 4) &&
                  fast.load(timer.base, 4) == steps &&
                  fast.load(timer.base, 4) == reference.load(timer.base, 4) &&
                  fast.load(timer.base + 4, 4) ==
                      reference.load(timer.base + 4, 4),
              "poll batching skipped an interrupt");
        check(fast.load(p.uart.base + IRQ_UART_STATUS, 1) ==
                      reference.load(p.uart.base + IRQ_UART_STATUS, 1) &&
                  fast.load(p.uart.base, 1) == reference.load(p.uart.base, 1),
              "poll batching changed UART state");
    };
    for (unsigned deadline = 0; deadline < 128; ++deadline)
    {
        compare(deadline, 1, 1);
        if (!deadline)
            continue;
        compare(deadline, 2, 2);
        compare(deadline, 8, 8);
        for (unsigned enabled : {1u, 2u, 3u})
            compare(deadline, 3, enabled);
    }
    // A full TX holding register becomes ready on tick 40.
    compare(39, 4, 4);
    // With a queue, the two writes delay the TX interrupt until the second
    // shifter load at tick 42. Compare with one step per instruction.
    p.uart_tx_depth = 4;
    compare(41, 4, 4);
    p.uart_tx_depth = 1;
    // The first byte completes on the taken branch. Looking only at the
    // next byte would skip the pending interrupt with budget left.
    compare(2, 2, 2, 15);
    // The last byte is followed by silence. The shortcut must still stop
    // when the batch timeout expires, on either half of the polling loop.
    p.uart_rx_depth = 4;
    p.uart_rx_trigger = 3;
    for (unsigned first = 1; first <= 8; ++first)
        compare(first + 120, 2, 2, 15, first);
}
} // namespace

int main(int argc, char **argv)
{
    check(argc == 3, "expected a profile name and M setting");
    const auto *p = rd::find_profile(argv[1]);
    check(p != nullptr, "unknown profile");
    const std::string_view expected_m = argv[2];
    check(expected_m == "on" || expected_m == "off", "invalid M setting");
    check(p->features.multiply == (expected_m == "on"), "profile M gate");
    cpu_data_and_uart_input();
    if (p->timer.size)
    {
        input_register(p->inputs, p->timer);
        timer_registers(p->timer);
        uart_arrivals(p->timer);
        uart_batches(p->timer);
        uart_transmit_queue(p->timer);
        interrupt_poll_equivalence(p->timer);
    }
    if (p->rom.size >= 8)
    {
        arithmetic(*p);
        doom_instructions(*p);
        if (p->ram.size >= 4)
            memory(*p);
        control(*p);
    }
    if (p->texel.size)
        texel_device(*p);
    if (p->texel.size == 64)
        texel_setup_device(*p);
    if (p->ram.size < 4 || p->uart.size < 8 || p->spi.size < 16 ||
        p->dma.size < 16)
        return 0;

    devices(*p);
    serial_arbitration(*p);
    completion_wait(*p);
    register_aliases(*p);
    if (p->rom.size >= 36)
        interrupts(*p);
    if (p->rom.size >= 20)
        for (unsigned count : {1u, 2u, 3u, 25u})
        {
            if (count > p->ram.size)
                continue;
            for (unsigned batch : {1u, 2u, 17u, 64u, 257u, 4096u})
                for (bool uart_pending : {false, true})
                    for (bool irq_enabled : {false, true})
                        poll_equivalence(*p, count, batch, uart_pending,
                                         irq_enabled);
        }
}
