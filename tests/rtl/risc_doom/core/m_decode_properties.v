`include "risc_doom_decode.vh"

// Compare both elaborations for every possible instruction word.
module m_decode_properties
    (input [31 : 0] word);
    wire claim;
    wire [2 : 0] op;
    wire [3 : 0] base_class, base_op, m_class, m_op;
    risc_doom_muldiv_decode ext(word,
                                claim,
                                op);
    risc_doom_decode base(.instruction(word),
                          .extension_claim(claim),
                          .extension_operation({1'b0, op}),
                          .unit_class(base_class),
                          .operation(base_op));
    risc_doom_decode #(.ENABLE_EXTENSION(1))
        m(.instruction(word),
          .extension_claim(claim),
          .extension_operation({1'b0, op}),
          .unit_class(m_class),
          .operation(m_op));
    always @*
    begin
        if ((word & 32'hfe00007f) == 32'h61)
        begin
            assert (base_class == `RD_CLASS_ILLEGAL);
            assert (m_class == `RD_CLASS_EXT && m_op == {1'b0, word[14 : 12]});
        end
        else
        begin
            assert (m_class == base_class && m_op == base_op);
        end
    end
endmodule
