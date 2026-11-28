// this module handles the sign logic for mdu
// i.e. whether the remainder and quotient will be neg
module div_sign_logic(
    // note: different from sa
    // sa gives value of sign bit 
    // a_signed tells the hardware if it should interpret a as signed num
    input logic     a_signed,
    input logic     b_signed,
    input logic     sa,
    input logic     sb,
    input logic     b_zero,     // i.e. divisor is 0

    // note: a_neg, b_neg != sa, sb
    // sa, sb: sign bits of a and b respectively
    // a_neg, b_neg: indicate if a/b is actually negative
    output logic    neg_quot,   // checks if quotient sign needs to be flipped
    output logic    neg_rem,
    output logic    a_neg,      // checks if dividend is indeed neg
    output logic    b_neg       // checks if divisor is indeed neg
);

always_comb begin
    a_neg = a_signed & sa;
    b_neg = b_signed & sb;

    // if b_zero = 1, quotient has to be -1 
    //(i.e. 1111) as given by loop so no flips
    neg_quot = (a_neg ^ b_neg) & ~b_zero;   
    neg_rem  = a_neg;   // sign of remainder = sign of dividend only (according to manual)

end

endmodule
