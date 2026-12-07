// this module finds pre_shift_sel
// which indicates whether the exponent and mantissa 
// need to be adjusted before the operation
module divsqrt_pre_shift_sel
import fpu_pkg::*;
(
    input logic                                 is_sqrt,
    input logic [FULL_MANT_WIDTH-1:0]           mant_a,
    input logic [FULL_MANT_WIDTH-1:0]           mant_b,
    input logic signed [EXP_SIGN_WIDTH-1:0]     ea,

    output logic    pre_shift_sel
);

logic signed [EXP_SIGN_WIDTH-1:0] e_unbiased;

always_comb begin
    pre_shift_sel = 1'b0;
    e_unbiased = ea - 'sd127;

    if((mant_a < mant_b) & ~is_sqrt) pre_shift_sel = 1'b1;
    // check the parity of the unbiased exponent
    else if(e_unbiased[0] == 1'b1 & is_sqrt) pre_shift_sel = 1'b1;

end

endmodule
