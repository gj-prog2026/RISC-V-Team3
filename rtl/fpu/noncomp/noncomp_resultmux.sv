module noncomp_resultmux
import fpu_pkg::*;
(
    input logic                     minmax_nv,
    input logic                     cmp_nv,
    input noncomp_sel_e             sel,
    input logic [DATA_WIDTH-1:0]    sgnj_result,
    input logic [DATA_WIDTH-1:0]    cmp_result,
    input logic [DATA_WIDTH-1:0]    minmax_result,
    input logic [DATA_WIDTH-1:0]    class_result,

    output logic                    nv,
    output logic [DATA_WIDTH-1:0]   result
);

always_comb begin
    nv = 1'b0;
    case(sel)
        NC_SGNJ: result = sgnj_result;
        NC_MINMAX: begin
            result = minmax_result;
            nv = minmax_nv;
        end
        NC_CMP: begin
            result = cmp_result;
            nv = cmp_nv;
        end
        NC_CLASS: result = class_result;
        default: result = '0;
    endcase

end

endmodule
