// Artix-7 DRP on the CPU clock. A single sequence converts the four
// internal sensors and VAUX1/9 and 2/10 in simultaneous sampling mode.
module arty_xadc
    (input wire clk, reset,
     output reg valid,
     output reg[95 : 0] sample);
    wire eos, ready;
    wire [15 : 0] value;
    reg [2 : 0] index;
    reg [6 : 0] addr;
    reg request, busy;

    // The openXC7 packer configures the dedicated analog switches in
    // the eight pads. There is no digital routing from the pads to DRP.
    XADC #(.INIT_40(16'h0000),
           .INIT_41(16'h4f0f),
           .INIT_42(16'h0400),
           .INIT_48(16'h4701),
           .INIT_49(16'h0006))
        adc(.DCLK(clk),
            .DADDR(addr),
            .DEN(request),
            .DWE(1'b0),
            .DI(16'b0),
            .RESET(1'b0),
            .CONVST(1'b0),
            .CONVSTCLK(1'b0),
            .VP(1'b0),
            .VN(1'b0),
            .VAUXP(16'b0),
            .VAUXN(16'b0),
            .EOS(eos),
            .DO(value),
            .DRDY(ready),
            .BUSY(),
            .EOC(),
            .JTAGBUSY(),
            .JTAGLOCKED(),
            .JTAGMODIFIED(),
            .OT(),
            .ALM(),
            .CHANNEL(),
            .MUXADDR());

    always @*
    begin
        case (index)
            0:
                addr = 7'h11; // input voltage
            1:
                addr = 7'h19; // input current
            2:
                addr = 7'h12; // external supply
            3:
                addr = 7'h1a; // core current
            4:
                addr = 7'h01; // core voltage
            5:
                addr = 7'h06; // BRAM voltage
            6:
                addr = 7'h02; // auxiliary voltage
            default:
                addr = 7'h00; // temperature
        endcase
    end

    always @(posedge clk)
    begin
        request <= 0;
        valid <= 0;
        if (reset)
        begin
            busy <= 0;
            index <= 0;
        end
        else if (eos)
        begin
            // Drop an incomplete burst instead of mixing two sequences.
            busy <= !busy;
            request <= !busy;
            index <= 0;
        end
        else if (busy && ready)
        begin
            sample <= {value[15 : 4], sample[95 : 12]};
            index <= index + 1'b1;
            request <= index != 7;
            valid <= index == 7;
            busy <= index != 7;
        end
    end
endmodule
