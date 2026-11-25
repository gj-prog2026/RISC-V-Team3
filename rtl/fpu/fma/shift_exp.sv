// this module checks the number of leading 0
// and return the maximum shift or the shifts exactly as required
// as well as the new exponent value
module shift_exp(
    input logic signed [9:0] exp_base,
    input logic [6:0] leading_zero,
    output logic signed [9:0] allowed_shift,
    output logic signed [9:0] exp_result
);

// convert leading zero to signed number to allow signed arithmetic
logic signed [9:0] s_leading_zero;
assign s_leading_zero = {3'b0, leading_zero};

always_comb begin
    if(s_leading_zero > exp_base) allowed_shift = exp_base;
    else allowed_shift = s_leading_zero;
    // a signed 1 is added as the place value of bit 74 is times by 2
    // due to the result being 76 bits not 75 bits ([74] -> [75])
    exp_result = exp_base - allowed_shift + 10'sb1;
end

endmodule
