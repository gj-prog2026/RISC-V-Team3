// this module works out how much the right shifter needs to move the 
// mantissa when turing the float into integer
module conv_f2i_shamt
import fpu_pkg::*;
(
    input  logic signed [EXP_SIGN_WIDTH-1:0]  exp_signed,

    output logic                              shamt_neg, // indicates whether the number exceeds 32 bit limit
    output logic [CONV_SHAMT_WIDTH-1:0]       shamt      // tells hardware how many bits to right shift
);

// correct pos of leading 1 = exp_signed - 127 (since fp is 1.m x 2^(exp_signed - 127))
// with "shamt" number of rshifts, pos = 31 - shamt
// solving: 31 - shamt = exp_signed - 127 -> shamt = 158 - exp_signed (158: CONV_EXP_OFFSET)
logic signed [EXP_SIGN_WIDTH-1:0] diff;
assign diff = $signed(EXP_SIGN_WIDTH'(CONV_EXP_OFFSET)) - exp_signed;

always_comb begin
    shamt = '0;
    shamt_neg = 1'b0;
    // when diff is too negative -> number is too big
    // but because this outputs the signal shamt_neg 
    // making hardware ignore shifter output -> doesn't need a clamp 
    if(diff < 0) shamt_neg = 1'b1;
    // when diff too +ve: number is too small but no flag to identify if normal/too big
    // need to clamp to fix it to a value (as every further shifts produces same result - sticky = 1 and int = 0)
    else if(diff > EXP_SIGN_WIDTH'(CONV_SHAMT_MAX)) shamt = CONV_SHAMT_WIDTH'(CONV_SHAMT_MAX);
    else shamt = CONV_SHAMT_WIDTH'(diff);
end

endmodule
