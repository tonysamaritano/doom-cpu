// Exercise datapath boundaries with the existing pixel and plane oracles.
void data_toggle(Test &test)
{
    Tables tables(test);
    PlaneOracle oracle;
    test.random_grants(0xa3c78d5e);

    // Touch every row entry, including the partially used fourth bank.
    // The first bounds pointer reads the final byte lane in the SRAM window.
    Plane plane;
    plane.first = stride - 1;
    plane.last = stride - 1;
    plane.altitude = 0x873a9e17;
    plane.xscale = 0x7fffffed;
    plane.yscale = 0x801230ee;
    plane.viewangle = UINT32_MAX;
    plane.bounds[stride - 1] = {0, height - 1};
    plane.publish(test, plane_address, ram_end - stride, bottoms);
    test.write(plane_go, plane_address);
    oracle.expect(test, tables, plane);
    test.drain();

    // Legal bounds can start below SRAM when the scanned suffix lies inside it.
    constexpr uint32_t low_bounds = ram_base - (stride - 1) + 4;
    plane.altitude = ~plane.altitude;
    plane.publish(test, ram_base + 60, low_bounds, low_bounds + 4);
    test.write(plane_go, ram_base + 60);
    oracle.expect(test, tables, plane);
    test.drain();
    test.write(plane_go, ram_base + 60);
    oracle.expect(test, tables, plane);
    test.drain();

    test.write(control, TEXEL_PIPELINE_V1_CONTROL_ROW_CACHE_CLEAR);
    oracle.clear();
    plane.altitude = 0;
    plane.fixed_colormap = maps + 0x600;
    plane.publish(test, plane_address, tops, ram_end - stride);
    test.write(plane_go, plane_address);
    oracle.expect(test, tables, plane);
    test.drain();
    // Drive the captured bottom tag from the last SRAM word to the first.
    plane.bounds[stride - 1] = {};
    plane.publish(test, plane_address, low_bounds, low_bounds + 4);
    test.write(plane_go, plane_address);
    test.drain();
    check(test.written_pixels == 4 * height,
          "coverage planes missed a cache row");
    test.reset();

    // Invalid external descriptors still reach validation, where the entire
    // pointer and range words must be observed before rejection.
    constexpr std::array<uint32_t, 5> patterns{UINT32_MAX, 0, 0xaaaaaaaa,
                                               0x55555555, 0};
    constexpr std::array<uint32_t, 5> descriptors{
        ram_base, ram_end - 64, ram_base + 60, plane_address, ram_base};
    for (unsigned i = 0; i < patterns.size(); ++i)
    {
        const auto pattern = patterns[i];
        std::array<uint32_t, 16> words;
        words.fill(pattern);
        test.words(descriptors[i], words);
        test.write(plane_go, descriptors[i]);
        test.drain(true);
        test.write(status, error_bit);

        test.write(wall_begin, pattern);
        for (unsigned word = 0; word < TEXEL_PIPELINE_V1_WALL_CONTEXT_WORDS;
             ++word)
            test.write(wall_data, pattern);
        test.write(wall_geometry, pattern);
        test.write(wall_scale, pattern);
        test.write(wall_go, pattern);
        test.drain(true);
        test.write(status, error_bit);

        test.submit(
            {true, pattern, pattern, pattern, pattern, pattern, pattern},
            false);
        test.drain(true);
        test.write(status, error_bit);
    }

    // Check invalid colormap words read from an otherwise valid context.
    WallContext bad_light;
    bad_light.publish(test);
    for (const auto pattern : patterns)
    {
        test.word(wall_lights, pattern);
        const Wall wall{0, 0, 0, 1, 1, texture};
        wall.submit(test);
        test.drain(true);
        test.write(status, error_bit);
    }
    test.word(wall_lights, tables.wall_light[0]);

    // Test both endpoints of four directory widths beyond Doom's normal
    // textures.
    constexpr uint32_t wide_directory = ram_base + 0x40000;
    constexpr uint32_t far_texture = ram_end - 128;
    WallContext context;
    context.distance = 0x7ffe123b;
    context.center_angle = 0;
    tables.angle[stride - 1] = 4095u << 19;
    tables.tan[4095] = 0x80000003;
    test.word(angles + 4 * (stride - 1), tables.angle[stride - 1]);
    test.word(tangent + 4 * 4095, tables.tan[4095]);
    const auto offset = fixed_mul(tables.tan[4095], context.distance);
    for (unsigned width = 12; width <= 15; ++width)
    {
        const auto last = (1u << width) - 1;
        test.word(wide_directory, texture + 1);
        test.word(wide_directory + 4 * last, far_texture);
        for (bool use_last : {false, true})
        {
            context.offset = offset + (use_last ? 0xffff0000u : 0);
            context.publish(test);
            constexpr unsigned x = stride - 1, y = height - 1;
            const Wall actual{x,     y,   y, 3, 0x80000001, wide_directory,
                              width, true};
            actual.submit(test);
            // The crafted offset maps to a known directory entry. Feed its
            // direct source to the oracle without sharing hardware indexing.
            const Wall expected{
                x, y, y, 3, actual.scale, use_last ? far_texture : texture + 1};
            expected.expect(test, tables, context);
            test.drain();
        }
    }

    // Distinguish each accelerated quotient byte range at its transition and
    // exercise wrapped position arithmetic for a column above the view center.
    constexpr std::array<unsigned, 18> scales{
        1,         0xff,       0x100,      0x101,      0x5555,     0xfffe,
        0xffff,    0x10000,    0x10001,    0xfffffe,   0xffffff,   0x1000000,
        0x1000001, 0x3fffffff, 0x40000000, 0x80000000, 0xbfffffff, UINT32_MAX};
    context.center = height - 1;
    context.mid = {0xaaaaaaaa, 0x55555555, UINT32_MAX};
    context.publish(test);
    for (unsigned i = 0; i < scales.size(); ++i)
    {
        const unsigned y = i % 2 ? height - 1 : 0;
        const Wall wall{
            stride - 1, y,         i == 0 ? height - 1 : y,
            i % 3 + 1,  scales[i], i % 2 ? far_texture : texture + (i & 3)};
        wall.submit(test);
        wall.expect(test, tables, context);
    }
    test.drain();

    // Reach both SRAM endpoints and exercise exact byte masking.
    test.submit({true, ram_end - 1, 0, 0x7f0000, 0x120034, far_texture, maps});
    test.submit(
        {false, framebuffer, 8, 0xfff9a03b, 0x7f89112f, ram_end - 4096, maps});
    test.drain();

    // Each bank can own all eight queued walls plus the in-flight wall.
    // A stalled wall keeps the current bank live until the other bank opens.
    const Wall blocker{3, 10, 10, 1, 1, texture};
    const Wall queued{7, 11, 11, 2, 4096, texture + 1};
    WallContext blocked_context;
    WallContext queued_context;
    queued_context.center = 0;
    queued_context.mid[1] = 0xfedcba98;
    for (unsigned bank = 0; bank < 2; ++bank)
    {
        blocked_context.publish(test, false);
        blocker.submit(test, false);
        blocker.expect(test, tables, blocked_context);
        queued_context.publish(test, false);
        queued.submit(test, false);
        queued.expect(test, tables, queued_context);

        bool queued_active = false;
        for (unsigned i = 0; i < 1000 && !queued_active; ++i)
        {
            const auto offer = test.cycle({}, false).sram;
            queued_active =
                offer && !offer->write && offer->addr == wall_lights + 4;
            if (offer && !queued_active)
                test.cycle();
        }
        check(queued_active,
              "second wall context did not reach its first SRAM request");
        for (unsigned slot = 0; slot < 8; ++slot)
        {
            queued.submit(test, false);
            queued.expect(test, tables, queued_context);
        }
        test.drain();
    }
}
