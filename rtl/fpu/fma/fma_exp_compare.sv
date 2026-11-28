// this module compares the exponent of the two values:
// (a*b) and c and calculate the number of bits to shift
// either shift the exact difference d or capped to max
module fma_exp_compare
import fpu_pkg::*;
(
    // exponents
    input logic signed [EXP_SIGN_WIDTH-1:0] ea,
    input logic signed [EXP_SIGN_WIDTH-1:0] eb,
    input logic signed [EXP_SIGN_WIDTH-1:0] ec,
    // c is zero
    input logic                 is_zero_c,

    // shift amount
    output logic [SHAMT_WIDTH-1:0]            shamt,
    // the base needed after shift
    output logic signed [EXP_SIGN_WIDTH-1:0]  exp_base 
);

// the value to be subtracted from exponent when number is normal
// in the formula for fp num: 1.[m] * 2 ^(exp - 127)
localparam logic signed [EXP_SIGN_WIDTH-1:0] BIAS      = 127;
// c's MSB, in RV32: (bit 74) - product units bit (47)
localparam logic signed [EXP_SIGN_WIDTH-1:0] HEAD      = 27;
// window width   
localparam logic signed [EXP_SIGN_WIDTH-1:0] MAX_SHIFT = 75; 

// exponent after multiplication
logic signed [EXP_SIGN_WIDTH-1:0] exp_prod;
assign exp_prod = ea + eb - BIAS;

// number of bits (distance) to shift
logic signed [EXP_SIGN_WIDTH-1:0] d;
assign d = exp_prod - ec + HEAD;

always_comb begin
    if(d <= (EXP_SIGN_WIDTH)'(0)) begin
        shamt = '0;
        exp_base = (is_zero_c == 1'b1) ? exp_prod + HEAD: ec;
    end
    else if(d < MAX_SHIFT) begin
        shamt = d[SHAMT_WIDTH-1:0];
        exp_base = exp_prod + HEAD;
    end
    else begin
        shamt = SHAMT_WIDTH'(MAX_SHIFT);
        exp_base = exp_prod + HEAD;
    end

end

endmodule
