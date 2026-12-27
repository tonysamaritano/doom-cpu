#include "frame.hpp"
#include "input.h"
#include <cstdio>
#include <cstdlib>

static void check(bool ok)
{
    if (!ok)
        std::abort();
}

int main()
{
    stream::Receiver receiver(17);
    uint8_t packet[STREAM_HEADER + STREAM_STRIPE]{'I', 'D', 'X', '1'};
    stream_write32(packet + 4, 17);
    auto part = [&](uint32_t frame, uint8_t id)
    {
        stream_write32(packet + 8, frame);
        packet[13] = id;
        memset(packet + STREAM_HEADER, id, STREAM_STRIPE);
        if (id == STREAM_PALETTE)
            stream_write32(packet + STREAM_HEADER, 0xf80007e0);
        return receiver.accept(
            packet,
            STREAM_HEADER + (id == STREAM_PALETTE ? 512 : STREAM_STRIPE));
    };
    check(!part(99, 51));
    check(!receiver.accept(packet, 3));
    packet[7] = 18;
    check(!part(42, 0));
    packet[7] = 17;
    check(!part(UINT32_MAX, 0));
    check(!receiver.accept(packet, sizeof(packet) - 1));
    for (int i = 49; i >= 0; --i)
        check(!part(UINT32_MAX, i));
    check(!part(0, 0));
    auto *first = part(UINT32_MAX, 50);
    check(first && first->number == UINT32_MAX);
    std::array<uint16_t, 64000> colors;
    first->render(colors.data());
    check(colors[0] == 0xf800 && colors[1280] == 0x07e0);
    check(!part(UINT32_MAX, 50));
    for (int i = 1; i < 51; ++i)
        if (i != 12)
            check(!part(0, i));
    for (int i = 0; i < 50; ++i)
        check(!part(1, i));
    check(part(1, 50) != nullptr);
    check(!part(0, 12));
    check(!part(1, 0));

    stream_receiver rx{};
    rx.session = 1;
    stream_controls keys{0, 1, 3};
    uint8_t message[STREAM_INPUT_SIZE];
    stream_encode(message, 2, 1, &keys);
    check(!stream_receive(&rx, message, sizeof(message)));
    auto send = [&](uint32_t seq)
    {
        stream_encode(message, 1, seq, &keys);
        return stream_receive(&rx, message, sizeof(message));
    };
    check(send(UINT32_MAX));
    check(!send(UINT32_MAX));
    check(!stream_receive(&rx, message, sizeof(message) - 1));
    int yaw;
    check(stream_sample(&rx, &yaw) == 1 && yaw == 3);
    check(stream_sample(&rx, &yaw) == 0 && yaw == 0);
    keys = {2, 3, UINT32_MAX};
    check(send(0));
    check(!send(UINT32_MAX));
    check(stream_sample(&rx, &yaw) == 2 && yaw == -4);
    check(stream_sample(&rx, &yaw) == 2 && yaw == 0);
    keys.held = 0;
    keys.yaw = 10000;
    check(send(8));
    check(stream_sample(&rx, &yaw) == 0 && yaw == 512);
    puts("Passed frame assembly, loss, wrap, palette, input edges and motion");
}
