`include "texel_pipeline_v1_regs.vh"

// The CPU checks permissions before posting. TP1 uses the same check on
// arrival and reports invalid command contents in its sticky STATUS bit.
module texel_pipeline_v1_access
    (input wire [5 : 0] addr,
     input wire [3 : 0] mask,
     input wire write,
     output reg fault);
    always @*
        case (addr)
            `TEXEL_PIPELINE_V1_REG_STATUS:
                fault = !(&mask);
            `TEXEL_PIPELINE_V1_REG_DEST, `TEXEL_PIPELINE_V1_REG_COUNT,
                `TEXEL_PIPELINE_V1_REG_POS, `TEXEL_PIPELINE_V1_REG_STEP,
                `TEXEL_PIPELINE_V1_REG_SOURCE, `TEXEL_PIPELINE_V1_REG_SPAN_GO,
                `TEXEL_PIPELINE_V1_REG_COLUMN_GO,
                `TEXEL_PIPELINE_V1_REG_PLANE_GO,
                `TEXEL_PIPELINE_V1_REG_WALL_CONTEXT_BEGIN,
                `TEXEL_PIPELINE_V1_REG_WALL_CONTEXT_DATA,
                `TEXEL_PIPELINE_V1_REG_WALL_GEOMETRY,
                `TEXEL_PIPELINE_V1_REG_WALL_SCALE,
                `TEXEL_PIPELINE_V1_REG_WALL_GO, `TEXEL_PIPELINE_V1_REG_CONTROL:
                fault = !write || !(&mask);
            default:
                fault = 1;
        endcase
endmodule
