#include "pin_script.h"
#include "../rtl/peripheral_test.h"
#include <sstream>

namespace
{
void syntax()
{
    std::ostringstream trace;
    for (auto text : {"",
                      "initial",
                      "initial ",
                      "initial 0\n\n",
                      "initial 1 2",
                      "initial  1",
                      "initial\t1",
                      "initial -1",
                      "initial 0x1",
                      "initial 512",
                      "initial 0\ninitial 1",
                      "after 41\n1 0",
                      "initial 0\n1 0",
                      "initial 0\nafter 41",
                      "initial 0\nafter 41\nafter 42\n1 0",
                      "initial 0\nfoo 2",
                      "initial 0\nafter \n1 1",
                      "initial 0\nafter 1\n1 1",
                      "initial 0\nafter 1g\n1 1",
                      "initial 0\nafter 41\n1 512",
                      "initial 0\nafter 41\n0 1",
                      "initial 0\nafter 41\n+1 1",
                      "initial 0\nafter 41\n2 0\n2 1",
                      "initial 0\nafter 41\n2 0\n1 1",
                      "initial 0\nafter 41\n18446744073709551616 1"})
    {
        std::istringstream input(text);
        try
        {
            PinScript pins(input, 9, trace);
            check(false, "Accepted malformed pin script");
        }
        catch (const std::invalid_argument &)
        {
        }
    }
    std::istringstream constant("initial 511");
    PinScript pins(constant, 9, trace);
    check(pins.done() && pins.advance(1) == 511 &&
              pins.levels(UINT64_MAX) == 511,
          "Held levels changed without a prompt");
    check(trace.str() == "pins edge 0 511\n", "Bad initial trace");
}

void sections()
{
    std::istringstream input("initial 4\nafter 616162\n1 3\n2 4\n10 0\n"
                             "after 616162\n1 256\nafter 00fF\n2 0\n");
    std::ostringstream trace;
    PinScript pins(input, 9, trace);
    pins.consume(1, 'a');
    pins.consume(2, 'a');
    pins.consume(3, 'a');
    pins.consume(4, 'b');
    check(pins.advance(4) == 4 && pins.advance(5) == 3, "First drive edge");
    pins.reset(5);
    check(pins.advance(6) == 4, "Reset lost scheduled release");
    pins.consume(7, 'a');
    pins.consume(8, 'a');
    pins.consume(9, 'b');
    pins.consume(12, 'a');
    pins.consume(13, 'a');
    pins.consume(14, 'b');
    check(pins.advance(15) == 0 && !pins.done(), "Reused early prompt bytes");
    pins.consume(16, 'a');
    pins.consume(17, 'a');
    pins.reset(17);
    pins.consume(18, 'b');
    check(pins.advance(19) == 0, "Spliced prompt across reset");
    pins.consume(20, 'a');
    pins.consume(21, 'a');
    pins.consume(22, 'b');
    pins.reset(22);
    check(pins.advance(23) == 256 && !pins.done(), "Reset rewound a section");
    pins.consume(24, 0);
    pins.consume(25, 255);
    check(pins.advance(26) == 256 && !pins.done(), "Ignored pending change");
    check(pins.advance(27) == 0 && pins.done(), "Missed final release");
    check(trace.str() == "pins edge 0 4\npins origin 4 1\npins edge 5 3\n"
                         "pins epoch 5\npins edge 6 4\npins edge 14 0\n"
                         "pins epoch 17\npins origin 22 2\npins epoch 22\n"
                         "pins edge 23 256\npins origin 25 3\npins edge 27 0\n",
          "Wrong origin or change trace");
}

void fresh_bytes()
{
    std::istringstream input("initial 0\nafter 6161\n4 1\nafter 6161\n1 2\n");
    std::ostringstream trace;
    PinScript pins(input, 9, trace);
    pins.consume(1, 'a');
    pins.consume(2, 'a');
    // No intervening calls to advance. Accept the first fresh byte on the
    // last drive edge, discarding both bytes of the previous match.
    pins.consume(6, 'a');
    check(pins.advance(7) == 1 && !pins.done(), "Reused a matched byte");
    pins.consume(8, 'a');
    check(pins.advance(9) == 2 && pins.done(), "Lost byte on final edge");
}

void stalls()
{
    std::istringstream input("initial 1\nafter 410d0a\n1 5\n2 0\n4 3\n");
    std::ostringstream trace;
    PinScript pins(input, 9, trace);
    constexpr uint64_t origin = uint64_t{1} << 32;
    pins.consume(origin - 2, 'A');
    pins.consume(origin - 1, '\r');
    pins.consume(origin, '\n');
    check(pins.advance(origin + 100) == 3 && pins.done(),
          "Missed stalled edges");
    check(pins.levels(origin) == 1 && pins.levels(origin + 1) == 5 &&
              pins.levels(origin + 2) == 0 && pins.levels(origin + 3) == 0 &&
              pins.levels(origin + 4) == 3,
          "Lost input history across a stall");

    std::istringstream lf("initial 0\nafter 410a\n1 5\n");
    PinScript wrong(lf, 9, trace);
    wrong.consume(1, 'A');
    wrong.consume(2, '\r');
    wrong.consume(3, '\n');
    check(wrong.advance(10) == 0 && !wrong.done(), "Matched LF against CRLF");
}

void overflow()
{
    std::ostringstream trace;
    std::istringstream input("initial 0\nafter 41\n1 1\n3 2\n");
    PinScript pins(input, 9, trace);
    try
    {
        pins.consume(UINT64_MAX - 2, 'A');
        check(false, "Accepted overflowing final offset");
    }
    catch (const std::overflow_error &)
    {
    }
    check(!pins.done() && pins.levels(UINT64_MAX) == 0,
          "Partially armed an overflowing section");
    std::istringstream same(input.str());
    PinScript limit(same, 9, trace);
    limit.consume(UINT64_MAX - 3, 'A');
    check(limit.advance(UINT64_MAX) == 2 && limit.done(),
          "Rejected final legal edge");
}
} // namespace

int main()
{
    syntax();
    sections();
    fresh_bytes();
    stalls();
    overflow();
}
