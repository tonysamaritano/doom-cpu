// Full-duplex MII. The CPU streams little-endian words. Packet RAM changes
// owners only via the length FIFOs. No descriptor is visible for a bad FCS.
module mii_mac
    #(parameter integer ENABLE_DMA = 0)
    (input wire clk, reset,
     input wire req_valid, req_write,
     input wire [1 : 0] req_word,
     input wire [3 : 0] req_mask,
     input wire [31 : 0] req_data,
     output wire req_ready, rsp_valid, rsp_fault,
     output wire [31 : 0] rsp_data,
     input wire rx_clk, rx_dv, rx_er,
     input wire [3 : 0] rxd,
     input wire dma_put, dma_commit,
     input wire [8 : 0] dma_address,
     input wire [31 : 0] dma_data,
     input wire [10 : 0] dma_length,
     output wire dma_space, rx_irq,
     input wire tx_clk,
     output reg tx_en,
     output reg [3 : 0] txd);

    function [31 : 0] crc4;
        input [31 : 0] state;
        input [3 : 0] nibble;
        integer i;
        begin
            crc4 = state;
            for (i = 0; i < 4; i = i + 1)
                crc4 = (crc4 >> 1) ^ ((crc4[0] ^ nibble[i]) ? 32'hedb88320 : 0);
        end
    endfunction

    // The PHY clocks may stop during reset and link negotiation.
    (* async_reg = "true" *) reg [1 : 0] rx_sync, tx_sync;
    always @(posedge rx_clk or posedge reset)
        if (reset)
            rx_sync <= 3;
        else
            rx_sync <= {rx_sync[0], 1'b0};
    always @(posedge tx_clk or posedge reset)
        if (reset)
            tx_sync <= 3;
        else
            tx_sync <= {tx_sync[0], 1'b0};
    wire rx_reset = rx_sync[1], tx_reset = tx_sync[1];

    // Byte offsets 0/4 are RX length (write to release) and RX data.
    // Offsets 8/12 are TX space (write length to commit) and TX data.
    wire rx_available, tx_space;
    assign rx_irq = rx_available;
    wire [10 : 0] rx_length;
    reg [8 : 0] read_word, write_word;
    reg [1 : 0] read_slot;
    reg write_slot;
    wire [10 : 0] tx_length = req_data[10 : 0];
    wire [10 : 0] rounded = tx_length + 3;
    wire submit_ok = req_data >= 14 && req_data <= 1514 &&
                     write_word == rounded[10 : 2];
    wire rx_access =
             rx_available &&
             ((req_word == 0 && req_write) ||
              (req_word == 1 && !req_write && {read_word, 2'b00} < rx_length));
    wire tx_access = tx_space && req_write &&
                     ((req_word == 2 && submit_ok) ||
                      (req_word == 3 && write_word < 379));
    wire status_read = !req_write && !req_word[0];
    wire legal = req_mask == 15 && (status_read || rx_access || tx_access);
    wire take = !reset && req_valid && legal;
    wire release_rx = take && req_word == 0 && req_write;
    wire commit_tx = take && req_word == 2 && req_write;
    reg response, fault, reading;
    reg [10 : 0] status;
    wire [31 : 0] rx_word;
    assign req_ready = !reset;
    assign rsp_valid = !reset && response;
    assign rsp_fault = rsp_valid && fault;
    assign rsp_data = reading ? rx_word : {21'b0, status};

    always @(posedge clk)
    begin
        response <= req_valid && !reset;
        fault <= !legal;
        reading <= take && req_word == 1;
        status <=
            req_word[1] ? {10'b0, tx_space} : (rx_available ? rx_length : 0);
        if (reset)
        begin
            read_slot <= 0;
            write_slot <= 0;
            read_word <= 0;
            write_word <= 0;
        end
        else
        begin
            if (release_rx)
            begin
                read_slot <= read_slot + 1'b1;
                read_word <= 0;
            end
            else if (take && req_word == 1)
                read_word <= read_word + 1'b1;
            if (commit_tx)
            begin
                write_slot <= !write_slot;
                write_word <= 0;
            end
            else if (take && req_word == 3)
                write_word <= write_word + 1'b1;
        end
    end

    // Reserve one of four 2 KiB slots at SFD. Ignore a frame in its
    // entirety when full, even if the CPU frees space halfway through it.
    reg [1 : 0] rx_slot;
    reg [27 : 0] assembly;
    reg [11 : 0] received;
    reg [31 : 0] rx_crc;
    reg preamble, frame, bad;
    wire rx_space;
    wire publish = !rx_dv && frame && !bad && !received[0] && received >= 128 &&
                   received <= 3036 && rx_crc == 32'hdebb20e3;
    async_fifo #(.ADDR_BITS(2),
                 .WIDTH(11))
        received_frames(.wr_clk(rx_clk),
                        .wr_reset(rx_reset),
                        .wr_valid(publish),
                        .wr_ready(rx_space),
                        .wr_data(received[11 : 1] - 11'd4),
                        .rd_clk(clk),
                        .rd_reset(reset),
                        .rd_valid(rx_available),
                        .rd_ready(release_rx),
                        .rd_data(rx_length));

    // The four FCS bytes flush any partial final word into RAM. The
    // descriptor excludes them. The consumer copies only the stated bytes.
    // Idle reads can collide with a write. Consumers sample only after
    // the length FIFO grants ownership and a fresh read has completed.
    dual_clock_ram #(.ADDR_BITS(11),
                     .CONTINUOUS_READ(1))
        rx_ram(.write_clk(rx_clk),
               .write(rx_dv && frame && !bad && received[2 : 0] == 7),
               .write_address({rx_slot, received[11 : 3]}),
               .write_data({rxd, assembly}),
               .read_clk(clk),
               .read(1'b1),
               .read_address({read_slot, read_word}),
               .read_data(rx_word));

    always @(posedge rx_clk)
    begin
        if (rx_reset || !rx_dv)
        begin
            preamble <= 0;
            frame <= 0;
            bad <= 0;
            received <= 0;
            rx_crc <= 32'hffffffff;
            if (rx_reset)
                rx_slot <= 0;
            else if (publish)
                rx_slot <= rx_slot + 1'b1;
        end
        else if (!frame)
        begin
            preamble <= rxd == 5;
            if (rx_er || (rxd != 5 && !(preamble && rxd == 13)))
                bad <= 1;
            if (preamble && rxd == 13)
            begin
                frame <= 1;
                bad <= bad || rx_er || !rx_space;
            end
        end
        else if (!bad)
        begin
            bad <= rx_er || received >= 3036;
            received <= received + 1'b1;
            rx_crc <= crc4(rx_crc, rxd);
            assembly <= {rxd, assembly[27 : 4]};
        end
    end

    // Keep the TX descriptor until the final FCS nibble leaves. A slot
    // can be filled by the CPU while the other slot is on the wire.
    wire [31 : 0] tx_word;
    reg [31 : 0] tx_crc;
    reg tx_slot;
    reg [11 : 0] cursor;
    reg [2 : 0] phase;
    localparam IDLE = 0, SYNC = 1, DATA = 2, FCS = 3, GAP = 4;
    wire tx_available;
    wire [10 : 0] cpu_length;
    wire cpu_sent;
    wire sent = phase == FCS && cursor == 7;
    async_fifo #(.ADDR_BITS(1),
                 .WIDTH(11))
        queued_frames(.wr_clk(clk),
                      .wr_reset(reset),
                      .wr_valid(commit_tx),
                      .wr_ready(tx_space),
                      .wr_data(tx_length),
                      .rd_clk(tx_clk),
                      .rd_reset(tx_reset),
                      .rd_valid(tx_available),
                      .rd_ready(cpu_sent),
                      .rd_data(cpu_length));

    wire [11 : 0] next_cursor = cursor + 1'b1;
    wire [8 : 0] fetch = phase == DATA ? next_cursor[11 : 3] : 0;
    dual_clock_ram #(.ADDR_BITS(10),
                     .CONTINUOUS_READ(1))
        tx_ram(.write_clk(clk),
               .write(take && req_word == 3),
               .write_address({write_slot, write_word}),
               .write_data(req_data),
               .read_clk(tx_clk),
               .read(1'b1),
               .read_address({tx_slot, fetch}),
               .read_data(tx_word));
    wire queued;
    wire [10 : 0] length;
    wire [31 : 0] outgoing;
    generate
        if (ENABLE_DMA != 0)
        begin : with_dma
            // Independent producer queues preserve the CPU's reservation from
            // its space read through its length write. Alternate whole packets
            // under contention. Never switch owners during a preamble or FCS.
            reg write_dma, read_dma, selected_dma, favor_dma;
            wire [31 : 0] dma_word;
            wire available_dma;
            wire [10 : 0] queued_length;
            wire dma_sent = sent && selected_dma;
            assign cpu_sent = sent && !selected_dma;
            async_fifo #(.ADDR_BITS(1),
                         .WIDTH(11))
                dma_frames(.wr_clk(clk),
                           .wr_reset(reset),
                           .wr_valid(dma_commit),
                           .wr_ready(dma_space),
                           .wr_data(dma_length),
                           .rd_clk(tx_clk),
                           .rd_reset(tx_reset),
                           .rd_valid(available_dma),
                           .rd_ready(dma_sent),
                           .rd_data(queued_length));
            always @(posedge clk)
            begin
                if (reset)
                    write_dma <= 0;
                else if (dma_commit)
                    write_dma <= !write_dma;
            end
            dual_clock_ram #(.ADDR_BITS(10),
                             .CONTINUOUS_READ(1))
                dma_ram(.write_clk(clk),
                        .write(dma_put),
                        .write_address({write_dma, dma_address}),
                        .write_data(dma_data),
                        .read_clk(tx_clk),
                        .read(1'b1),
                        .read_address({read_dma, fetch}),
                        .read_data(dma_word));
            always @(posedge tx_clk)
            begin
                if (tx_reset)
                begin
                    read_dma <= 0;
                    selected_dma <= 0;
                    favor_dma <= 0;
                end
                else
                begin
                    if (phase == IDLE)
                        selected_dma <=
                            available_dma && (!tx_available || favor_dma);
                    if (sent)
                        favor_dma <= !selected_dma;
                    if (dma_sent)
                        read_dma <= !read_dma;
                end
            end
            assign queued = tx_available || available_dma;
            assign length = selected_dma ? queued_length : cpu_length;
            assign outgoing = selected_dma ? dma_word : tx_word;
        end
        else
        begin : cpu_only
            wire unused_dma =
                     |{dma_put, dma_commit, dma_address, dma_data, dma_length};
            assign dma_space = 0;
            assign cpu_sent = sent;
            assign queued = tx_available;
            assign length = cpu_length;
            assign outgoing = tx_word;
        end
    endgenerate
    wire [11 : 0] limit = length < 60 ? 12'd120 : {length, 1'b0};
    wire [3 : 0] nibble = cursor[11 : 1] < length
                              ? outgoing[{cursor[2 : 0], 2'b00} +: 4]
                              : 0;
    always @(posedge tx_clk)
    begin
        if (tx_reset)
        begin
            phase <= IDLE;
            tx_slot <= 0;
            cursor <= 0;
            tx_en <= 0;
            txd <= 0;
        end
        else
        begin
            if (cpu_sent)
                tx_slot <= !tx_slot;
            tx_en <= phase == SYNC || phase == DATA || phase == FCS;
            cursor <= next_cursor;
            case (phase)
                IDLE: begin
                    cursor <= 0;
                    if (queued)
                        phase <= SYNC;
                end
                SYNC: begin
                    txd <= cursor == 15 ? 13 : 5;
                    tx_crc <= 32'hffffffff;
                    if (cursor == 15)
                    begin
                        cursor <= 0;
                        phase <= DATA;
                    end
                end
                DATA: begin
                    txd <= nibble;
                    tx_crc <= crc4(tx_crc, nibble);
                    if (next_cursor == limit)
                    begin
                        cursor <= 0;
                        phase <= FCS;
                    end
                end
                FCS: begin
                    txd <= ~tx_crc[3 : 0];
                    tx_crc <= tx_crc >> 4;
                    if (sent)
                    begin
                        phase <= GAP;
                        cursor <= 0;
                    end
                end
                default:
                    if (cursor == 23)
                        phase <= IDLE;
            endcase
        end
    end
endmodule
