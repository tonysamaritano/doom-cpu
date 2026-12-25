#include "../../peripheral_test.h"
#include "Vinstruction_cache.h"

int main()
{
    Vinstruction_cache cache;
    auto reset = [&]
    {
        cache.reset = 1;
        cache.eval();
        check(!cache.req_ready && !cache.mem_valid && !cache.rsp_valid,
              "reset leaked a transfer");
        tick(cache);
        cache.reset = 0;
    };
    auto request = [&](unsigned address)
    {
        cache.req_valid = 1;
        cache.req_addr = address;
        cache.eval();
        check(cache.req_ready, "lookup not accepted");
        tick(cache);
        cache.req_valid = 0;
        cache.eval();
    };
    auto miss = [&](unsigned address)
    {
        request(address);
        check(!cache.rsp_valid, "invalid tag hit");
        tick(cache);
        for (int i = 0; i < 3; ++i)
        {
            cache.eval();
            check(cache.mem_valid && cache.mem_addr == address &&
                      !cache.req_ready,
                  "miss offer unstable");
            tick(cache);
        }
        cache.mem_ready = 1;
        tick(cache);
        cache.mem_ready = 0;
        cache.eval();
        check(!cache.mem_valid && !cache.rsp_valid && !cache.req_ready,
              "outstanding read reissued");
    };
    auto fill = [&](unsigned value)
    {
        cache.mem_rsp_valid = 1;
        cache.mem_rsp_data = value;
        cache.eval();
        check(cache.rsp_valid && cache.rsp_data == value, "miss reply");
        tick(cache);
        cache.mem_rsp_valid = 0;
        tick(cache); // Registered fill writes the synchronous cache array.
    };
    auto hit = [&](unsigned address, unsigned value)
    {
        request(address);
        check(cache.rsp_valid && cache.rsp_data == value && !cache.mem_valid,
              "hit made backing request or returned wrong word");
    };
    reset();
    for (unsigned i = 0; i < 4; ++i)
    {
        miss(i * 4);
        fill(100 + i);
    }
    for (unsigned i = 0; i < 4; ++i)
        hit(i * 4, 100 + i);
    miss(0x80000008);
    fill(222);
    hit(0x80000008, 222);
    miss(8);
    reset();
    miss(0); // reset canceled the outstanding read and invalidated other lines
    fill(999);
    hit(0, 999);

    // A second request can arrive before the first lookup discovers a miss.
    // The backing offer keeps the first address until acknowledged.
    request(0x204);
    request(0);
    check(cache.mem_valid && cache.mem_addr == 0x204, "lost older miss");
    cache.mem_ready = 1;
    tick(cache);
    cache.mem_ready = 0;
    fill(44);
    tick(cache); // Replay the lookup; these two words map to different sets.
    cache.eval();
    check(cache.rsp_valid && cache.rsp_data == 999, "lost queued cache hit");

    // Repeat with a different saved address. Replaying a stale zero would
    // pass the first case. This younger lookup must miss in its own set.
    request(0x408);
    request(0x10c);
    check(cache.mem_valid && cache.mem_addr == 0x408, "older miss changed");
    cache.mem_ready = 1;
    tick(cache);
    cache.mem_ready = 0;
    fill(55);
    tick(cache);
    cache.eval();
    check(!cache.rsp_valid, "queued miss replayed a stale hit");
    tick(cache);
    cache.eval();
    check(cache.mem_valid && cache.mem_addr == 0x10c, "wrong queued miss");
    cache.mem_ready = 1;
    tick(cache);
    cache.mem_ready = 0;
    fill(66);
    hit(0x408, 55);
    hit(0x10c, 66);
}
