// PRESENT freezes the palette. The ordered graphics command starts the
// index copy. The consumer owns both arrays only after the synchronized
// capture reply and palette_ready, until it releases the snapshot.
module frame_capture
    (input wire clk, reset, gfx_clk, gfx_reset,
     input wire palette_write, present,
     input wire [23 : 0] data,
     output wire palette_ready,
     input wire capture,
     output reg copying,
     output reg [13 : 0] source,
     input wire [31 : 0] source_data,
     input wire source_valid,
     output wire captured,
     input wire read,
     input wire [13 : 0] word_address,
     output wire [31 : 0] word,
     input wire [7 : 0] index,
     output wire [15 : 0] pixel);

    // The FIFO head owns the highest-priority graphics SRAM port until
    // the last read response. Tag reads so the preceding write's response
    // cannot be mistaken for word zero. Shared reset invalidates both sides.
    localparam [13 : 0] LAST_WORD = 15999;
    reg [13 : 0] destination;
    reg reading;
    wire put = reading && source_valid && !gfx_reset;
    assign captured = put && destination == LAST_WORD;
    always @(posedge gfx_clk)
    begin
        if (gfx_reset)
        begin
            copying <= 0;
            reading <= 0;
            source <= 0;
        end
        else
        begin
            reading <= copying;
            if (capture)
            begin
                copying <= 1;
                source <= 0;
            end
            if (copying)
            begin
                destination <= source;
                source <= source + 1'b1;
                if (source == LAST_WORD)
                    copying <= 0;
            end
        end
    end

    // The display gets an immutable palette alongside its image. Firmware
    // can replace any staging entry during a transfer. Copy all 256 entries
    // while the graphics side captures the frame, before returning PRESENT.
    reg [7 : 0] entry;
    reg loading;
    assign palette_ready = !loading;
    // The bridge owns the port until the last copy wraps entry to zero.
    // Keep PRESENT decode off the palette RAM address path.
    always @(posedge clk)
        if (reset)
            entry <= 0;
        else if (loading)
            entry <= entry + 1'b1;
    always @(posedge clk)
        if (reset)
            loading <= 0;
        else if (present)
            loading <= 1;
        else if (loading && &entry)
            loading <= 0;

    dual_clock_ram snapshot(.write_clk(gfx_clk),
                            .write(put),
                            .write_address(destination),
                            .write_data(source_data),
                            .read_clk(clk),
                            .read(read),
                            .read_address(word_address),
                            .read_data(word));
    frame_palette palette(.clk(clk),
                          .write(palette_write),
                          .write_address(data[23 : 16]),
                          .write_data(data[15 : 0]),
                          .copy(loading),
                          .entry(entry),
                          .index(index),
                          .pixel(pixel));
endmodule
