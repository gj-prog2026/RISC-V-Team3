module divsqrt_post
import fpu_pkg::*;
(
    // signals coming in from R1 
    input  logic [DIVSQRT_WIDTH-1:0]          partial_rem,
    input  logic [DIVSQRT_WIDTH-1:0]          divisor,
    input  logic [QUOT_WIDTH-1:0]             quotient,
    input  logic signed [EXP_SIGN_WIDTH-1:0]  exp_base,     // from divsqrt_exp_unit

    // to fpu_rounder
    output logic signed [EXP_SIGN_WIDTH-1:0]  exp_result,
    output logic [FULL_MANT_WIDTH-1:0]        mant_result,
    output logic       g,
    output logic       r,
    output logic       s
);

logic [DIVSQRT_WIDTH-1:0] corr_rem;
logic tiny;   // checks if the result is a subnormal
logic sticky;
logic signed [EXP_SIGN_WIDTH-1:0] shamt;    

logic [2*QUOT_WIDTH-1:0] shifted;

always_comb begin
    // check if partial_rem is -ve: if yes, correct by corr_rem = partial_rem + divisor
    corr_rem = (partial_rem[DIVSQRT_WIDTH-1] == 1'b1) ? partial_rem + divisor : partial_rem;
    sticky = corr_rem != '0;

    tiny = (exp_base < 'sd1);
    exp_result = tiny ? EXP_SIGN_WIDTH'(1) : exp_base;

    shamt = tiny ? ('sd1 - exp_base) : '0;
    shifted = {quotient, 26'b0} >> shamt;

    // clamp logic - when all bits are shifted out
    if(shamt >= EXP_SIGN_WIDTH'(QUOT_WIDTH)) begin
        mant_result = '0;
        g = 0;
        r = 0;
        s = |quotient | sticky;
    end 
    else begin
        // slicing the result
        mant_result = shifted[2*QUOT_WIDTH-1: 2*QUOT_WIDTH-1 - MANT_WIDTH];
        g = shifted[2*QUOT_WIDTH-1 - MANT_WIDTH-1];
        r = shifted[2*QUOT_WIDTH-1 - MANT_WIDTH-2];
        // all remainder bits in shifted ORed together
        // then ORed with the sticky bit further
        s = |shifted[2*QUOT_WIDTH-1 - MANT_WIDTH-3:0] | sticky; 
    end
end

endmodule
