// Resume an RD32I firmware state on the mapped core and trace a short window.
//
// The interpreter's --snapshot gives the PC, registers and SRAM at a step
// boundary. A preamble at the reset address loads x1-x31 and jumps to the PC.
// Instruction and data ports answer on the next cycle and SRAM is always
// ready, matching the SoC's ROM and SRAM for code that touches neither MMIO
// nor ROM data. Every retirement is printed so the window can be checked
// against the interpreter.
#include "Vrisc_doom_core.h"
#include "verilated_vcd_c.h"
#include <charconv>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iterator>
#include <optional>
#include <vector>

namespace
{
[[noreturn]] void fail(const char *message)
{
    std::fprintf(stderr, "doom_window: %s\n", message);
    std::exit(1);
}

std::vector<uint8_t> read(const char *path)
{
    std::ifstream file(path, std::ios::binary);
    if (!file)
        fail("cannot read input");
    return {std::istreambuf_iterator<char>(file), {}};
}

uint32_t word(const std::vector<uint8_t> &bytes, size_t offset)
{
    return uint32_t(bytes[offset]) | (uint32_t(bytes[offset + 1]) << 8) |
           (uint32_t(bytes[offset + 2]) << 16) |
           (uint32_t(bytes[offset + 3]) << 24);
}

uint32_t lui(unsigned rd, uint32_t value)
{
    return (value & 0xfffff000u) | (rd << 7) | 5u;
}

uint32_t addi(unsigned rd, unsigned rs1, int value)
{
    return ((static_cast<uint32_t>(value) & 0xfffu) << 20) | (rs1 << 15) |
           (rd << 7) | 3u;
}

uint32_t jal(unsigned rd, int displacement)
{
    return (static_cast<uint32_t>(displacement / 2) << 12) | (rd << 7) | 15u;
}
} // namespace

int main(int argc, char **argv)
{
    // vcd snapshot rom cycles
    if (argc != 5)
        fail("usage: doom_window OUT.vcd STATE.bin ROM.bin CYCLES");
    const auto state = read(argv[2]);
    if (state.size() < 148 || std::memcmp(state.data(), "RDSNAP1", 8))
        fail("not an RDSNAP1 snapshot");
    const uint32_t pc = word(state, 8);
    uint32_t regs[32];
    for (unsigned r = 0; r < 32; ++r)
        regs[r] = word(state, 12 + 4 * r);
    const uint32_t ram_base = word(state, 140), ram_size = word(state, 144);
    if (!ram_size || (ram_base | ram_size) & 3u ||
        uint64_t(ram_base) + ram_size > (uint64_t(1) << 32) ||
        state.size() != 148 + size_t(ram_size))
        fail("invalid snapshot SRAM range");
    std::vector<uint8_t> ram(state.begin() + 148, state.end());
    auto rom_bytes = read(argv[3]);
    if ((pc & 3u) || size_t(pc) + 4 > rom_bytes.size())
        fail("snapshot PC is outside the aligned ROM");
    const char *cycles_end = argv[4] + std::strlen(argv[4]);
    unsigned cycles = 0;
    const auto parsed = std::from_chars(argv[4], cycles_end, cycles);
    if (parsed.ec != std::errc{} || parsed.ptr != cycles_end || cycles == 0)
        fail("invalid cycle count");

    // Substitute the register setup during boot, then expose the original ROM.
    std::vector<uint32_t> preamble;
    for (unsigned r = 1; r < 32; ++r)
    {
        const uint32_t high = (regs[r] + 0x800u) & 0xfffff000u;
        preamble.push_back(lui(r, high));
        preamble.push_back(addi(r, r, int32_t(regs[r] - high)));
    }
    const size_t jump_pc = 4 * preamble.size();
    if (pc <= jump_pc)
        fail("snapshot PC overlaps the preamble");
    const size_t jump = pc - jump_pc;
    if (jump > 1048574)
        fail("snapshot PC is outside the preamble jump range");
    preamble.push_back(jal(0, static_cast<int>(jump)));
    std::fprintf(stderr, "preamble %zu instructions, resume at 0x%08x\n",
                 preamble.size(), pc);

    VerilatedContext context;
    context.threads(1);
    context.traceEverOn(true);
    Vrisc_doom_core dut(&context);
    dut.irq_external = 0;
    VerilatedVcdC trace;
    dut.trace(&trace, 1);
    trace.set_time_resolution("1ns");
    trace.set_time_unit("1ns");
    trace.open(argv[1]);
    if (!trace.isOpen())
        fail("cannot open VCD");

    struct Response
    {
        uint32_t data;
    };
    std::optional<Response> fetched, loaded;
    uint64_t tick = 0;
    bool resumed = false;
    for (unsigned cycle = 0; cycle < cycles; ++cycle)
    {
        const bool reset = cycle < 2;
        dut.clk = 0;
        dut.reset = reset;
        dut.imem_req_ready = 1;
        dut.dmem_req_ready = 1;
        dut.imem_rsp_valid = !reset && fetched.has_value();
        dut.imem_rsp_data = fetched ? fetched->data : 0;
        dut.dmem_rsp_valid = !reset && loaded.has_value();
        dut.dmem_rsp_data = loaded ? loaded->data : 0;
        dut.eval();
        trace.dump(tick++);
        fetched.reset();
        loaded.reset();
        if (!reset)
        {
            if (dut.halted)
                fail("core halted");
            if (dut.retire_valid)
            {
                std::printf("retire cycle=%u pc=0x%08x", cycle,
                            unsigned(dut.retire_pc));
                if (dut.wb_write)
                    std::printf(" r%u=0x%08x", unsigned(dut.wb_rd),
                                unsigned(dut.wb_data));
                std::printf("\n");
            }
            if (dut.imem_req_valid)
            {
                const uint32_t address = dut.imem_req_addr;
                resumed |= address == pc;
                const uint32_t index = address / 4;
                if (!resumed && index < preamble.size())
                    fetched = Response{preamble[index]};
                else
                {
                    if (size_t(address) + 4 > rom_bytes.size())
                        fail("instruction fetch outside ROM");
                    fetched = Response{word(rom_bytes, address)};
                }
            }
            if (dut.dmem_req_valid)
            {
                const uint32_t address = dut.dmem_req_addr & ~3u;
                if (address - ram_base >= ram_size)
                    fail("data access outside SRAM");
                uint8_t *bytes = ram.data() + (address - ram_base);
                if (dut.dmem_req_write)
                {
                    for (unsigned lane = 0; lane < 4; ++lane)
                        if (dut.dmem_req_mask & (1u << lane))
                            bytes[lane] = dut.dmem_req_data >> (8 * lane);
                    std::printf("store cycle=%u address=0x%08x mask=%x "
                                "data=0x%08x\n",
                                cycle, unsigned(dut.dmem_req_addr),
                                unsigned(dut.dmem_req_mask),
                                unsigned(dut.dmem_req_data));
                    loaded = Response{0};
                }
                else
                    loaded = Response{word(ram, address - ram_base)};
            }
        }
        dut.clk = 1;
        dut.eval();
        trace.dump(tick++);
    }
    if (!resumed)
        fail("cycle count ended before the snapshot PC was fetched");
    trace.close();
    return 0;
}
