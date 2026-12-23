// Mode 0, MSB first. Pulse start only while idle. The byte owns its
// divider (clocks per half-period minus one) through the last falling edge.
module spi_byte
    #(parameter integer TIMER_BITS = 1)
    (input wire clk, reset, start,
     input wire [TIMER_BITS - 1 : 0] reload,
     input wire [7 : 0] data,
     input wire miso,
     output reg busy, sclk,
     output wire mosi,
     output reg [7 : 0] received);
    reg rx_bit;
    reg [TIMER_BITS - 1 : 0] timer, divider;
    reg [2 : 0] bit_count;
    reg [7 : 0] shift;
    assign mosi = busy && shift[7];
    always @(posedge clk)
    begin
        if (reset)
        begin
            busy <= 0;
            rx_bit <= 0;
            sclk <= 0;
            shift <= 0;
            received <= 0;
            timer <= 0;
            bit_count <= 0;
        end
        else if (start)
        begin
            shift <= data;
            busy <= 1;
            divider <= reload;
            timer <= reload;
            bit_count <= 0;
        end
        else if (busy)
        begin
            if (timer != 0)
                timer <= timer - 1'b1;
            else
            begin
                timer <= divider;
                sclk <= !sclk;
                if (!sclk)
                    rx_bit <= miso;
                else
                begin
                    shift <= {shift[6 : 0], rx_bit};
                    bit_count <= bit_count + 1'b1;
                    if (bit_count == 7)
                    begin
                        received <= {shift[6 : 0], rx_bit};
                        busy <= 0;
                    end
                end
            end
        end
    end
endmodule
