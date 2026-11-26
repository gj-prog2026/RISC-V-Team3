// this module compares the exponent of the two values:
// (a*b) and c and calculate the number of bits to shift
// either shift the exact difference d or capped to max
module exp_compare
import fpu_pkg::*;
(
    // exponents
    input logic [EXP_WIDTH-1:0] ea,
    input logic [EXP_WIDTH-1:0] eb,
    input logic [EXP_WIDTH-1:0] ec,
    // c is zero
    input logic                 is_zero_c,

    // shift amount
    output logic [SHAMT_WIDTH-1:0]                        shamt,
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

// exponents (signed) as any computation with unsigned number
// result will be unsigned which is not what we want
logic signed [EXP_SIGN_WIDTH-1:0] ea_s;
assign ea_s = {{(EXP_SIGN_WIDTH-EXP_WIDTH){1'b0}}, ea};

logic signed [EXP_SIGN_WIDTH-1:0] eb_s;
assign eb_s = {{(EXP_SIGN_WIDTH-EXP_WIDTH){1'b0}}, eb};

logic signed [EXP_SIGN_WIDTH-1:0] ec_s;
assign ec_s = {{(EXP_SIGN_WIDTH-EXP_WIDTH){1'b0}}, ec};

// exponent after multiplication
logic signed [EXP_SIGN_WIDTH-1:0] exp_prod;
assign exp_prod = ea_s + eb_s - BIAS;

// number of bits (distance) to shift
logic signed [EXP_SIGN_WIDTH-1:0] d;
assign d        = exp_prod - ec_s + HEAD;

always_comb begin
    if(d <= (EXP_SIGN_WIDTH)'(0)) begin
        shamt = 7'b0;
        exp_base = (is_zero_c == 1'b1) ? exp_prod + HEAD: ec_s;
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
