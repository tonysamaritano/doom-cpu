`include "risc_doom_decode.vh"
`include "risc_doom_muldiv_ops.vh"

// Compare every feature combination against the D encoding and the M decoder.
module d_decode_properties
    (input [31 : 0] word);
    wire claim;
    wire [3 : 0] extension_op, regular_class, regular_op;
    risc_doom_muldiv_decode ext(.instruction(word),
                                .claim(claim),
                                .operation(extension_op));
    risc_doom_decode #(.ENABLE_EXTENSION(1))
        regular(.instruction(word),
                .extension_claim(claim),
                .extension_operation(extension_op),
                .unit_class(regular_class),
                .operation(regular_op));
    wire family_d = (word & 32'hfe00007f) == 32'h63;
    genvar mask;
    generate
        for (mask = 0; mask < 8; mask = mask + 1)
        begin : features
            wire [3 : 0] unit_class, operation;
            wire [4 : 0] rd, rs1, rs2;
            risc_doom_decode #(.ENABLE_EXTENSION(1),
                               .ENABLE_DFIX((mask & 1) != 0),
                               .ENABLE_DSPOT((mask & 2) != 0),
                               .ENABLE_DLBUX((mask & 4) != 0))
                decoded(.instruction(word),
                        .extension_claim(claim),
                        .extension_operation(extension_op),
                        .unit_class(unit_class),
                        .operation(operation),
                        .rd(rd),
                        .rs1(rs1),
                        .rs2(rs2));
            always @*
            begin
                assert ({rd, rs1, rs2} ==
                        {word[11 : 7], word[19 : 15], word[24 : 20]});
                if (family_d && (mask & 1) != 0 && word[14 : 12] == 0)
                    assert ({unit_class, operation} ==
                            {`RD_CLASS_EXT, `RISC_DOOM_MULDIV_FIXMUL});
                else if (family_d && (mask & 1) != 0 && word[14 : 12] == 1)
                    assert ({unit_class, operation} ==
                            {`RD_CLASS_EXT, `RISC_DOOM_MULDIV_FIXDIV});
                else if (family_d && (mask & 2) != 0 && word[24 : 20] == 0 &&
                         word[14 : 12] == 2)
                    assert (unit_class == `RD_CLASS_SPOT);
                else if (family_d && (mask & 4) != 0 && word[14 : 12] == 3)
                    assert ({unit_class, operation} ==
                            {`RD_CLASS_LOAD, `RD_OP_LBUX});
                else
                    assert ({unit_class, operation} ==
                            {regular_class, regular_op});
            end
        end
    endgenerate
endmodule
