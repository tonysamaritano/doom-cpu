#include "Vsram.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <random>
#include <vector>

namespace
{
Vsram dut;
std::vector<uint32_t> memory(TEST_WORDS);
bool pending;
uint32_t previous, read_mask;

void cycle(unsigned address, unsigned mask, bool write, uint32_t data = 0,
           bool reset = false, bool valid = true)
{
    dut.clk = 0;
    dut.reset = reset;
    dut.req_valid = valid;
    dut.req_write = write;
    dut.req_data = data;
    dut.req_mask = mask;
    dut.word_address = address;
    dut.eval();

    if (dut.rsp_valid != (!reset && pending) ||
        (dut.rsp_valid && ((dut.rsp_data ^ memory[previous]) & read_mask)))
    {
        std::fprintf(stderr,
                     "SRAM mismatch after word %u, mask %08x, reset %d\n",
                     previous, read_mask, reset);
        std::exit(1);
    }

    dut.clk = 1;
    dut.eval();
    pending = valid && !reset;
    previous = address;
    read_mask = 0;
    if (!pending)
        return;
    for (unsigned lane = 0; lane < 4; ++lane)
    {
        if (!(mask & (1u << lane)))
            continue;
        uint32_t bits = 255u << (8 * lane);
        if (write)
            memory[address] = (memory[address] & ~bits) | (data & bits);
        else
            read_mask |= bits;
    }
}
} // namespace

int main()
{
    cycle(0, 0, false, 0, true);
    std::mt19937 random(0x1543db92);
    // Power-up storage is unspecified. Initialize through the actual port.
    for (unsigned i = 0; i < TEST_WORDS; ++i)
        cycle(i, 15, true, random());
    for (unsigned i = 0; i < TEST_WORDS; ++i)
        cycle(i, 15, false);

    for (unsigned bank = 0; bank < TEST_WORDS; bank += 1024)
    {
        for (unsigned mask = 0; mask < 16; ++mask)
        {
            unsigned word = bank + 1023;
            cycle(word, mask, true, random());
            cycle(word, 15, false);
            cycle((word + 1) % TEST_WORDS, mask, false);
            // Reset cancels the pending response and the offered write.
            cycle(word, 15, true, ~memory[word], true);
            cycle(word, 15, false);
        }
    }
    for (unsigned i = 0; i < TEST_WORDS * 2; ++i)
    {
        unsigned word = random() % TEST_WORDS;
        unsigned control = random();
        cycle(word, control & 15, control & 16, random(),
              (control & 0xfe0) == 0, control & 0x1000);
    }
    // Re-read everything, including writes whose acknowledgement was canceled.
    for (unsigned i = 0; i < TEST_WORDS; ++i)
        cycle(i, 15, false);
    cycle(0, 0, false, 0, false, false);
    dut.final();
}
