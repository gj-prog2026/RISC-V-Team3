// this module checks the number of leading 0
// and return the maximum shift or the shifts exactly as required
// as well as the new exponent value
module fma_shift_exp
import fpu_pkg::*;
(
    input logic signed [EXP_SIGN_WIDTH-1:0] exp_base,
    input logic [LZC_WIDTH-1:0] leading_zero,
    output logic signed [EXP_SIGN_WIDTH-1:0] allowed_shift,
    output logic signed [EXP_SIGN_WIDTH-1:0] exp_result
);

// convert leading zero to signed number to allow signed arithmetic
logic signed [EXP_SIGN_WIDTH-1:0] s_leading_zero;
assign s_leading_zero = {{(EXP_SIGN_WIDTH-LZC_WIDTH){1'b0}}, leading_zero};

always_comb begin
    if(s_leading_zero > exp_base) allowed_shift = exp_base;
    else allowed_shift = s_leading_zero;
    // a signed 1 is added as the place value of bit 74 is times by 2
    // due to the result being 76 bits not 75 bits ([74] -> [75])
    exp_result = exp_base - allowed_shift + 1;      // by default in System Verilog, unsized 1 is a signed 32-bit int
end

endmodule
