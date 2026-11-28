module mul_signed_multiply 
import mdu_pkg::*;
(
    input logic signed [EXT_WIDTH-1:0]     a_ext_signed,
    input logic signed [EXT_WIDTH-1:0]     b_ext_signed,

    output logic [EXT_WIDTH*2-1:0]  prod
);

// no need to make it signed (set by the operands)
assign prod = a_ext_signed * b_ext_signed;

endmodule
