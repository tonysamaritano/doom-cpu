// Count the 256 writes independently of the address at the palette RAM.
// No new PRESENT can disturb the copy, even if the pixel reply arrives first.
reg [8 : 0] remaining;
always @(posedge clk)
    if (reset)
        remaining <= 0;
    else if (start_capture)
        remaining <= 256;
    else if (remaining != 0)
        remaining <= remaining - 1'b1;

wire copying_palette;
wire [7 : 0] palette_address;
(* keep *) wire palette_safe =
                    remaining <= 256 && copying_palette == (remaining != 0) &&
                    palette_ready == !copying_palette &&
                    (!copying_palette || (pending && !start_capture)) &&
                    palette_address == -remaining[7 : 0];
