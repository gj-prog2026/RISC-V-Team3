// this module produces the result required for rounder to round
// with all bits shifted as much as possible
module normaliser(
    input logic signed [9:0] allowed_shift,
    input logic [75:0] result,
    // need the hidden bit
    output logic [23:0] mant_result,
    // guard bit
    output logic g,
    // round bit
    output logic r,
    // sticky bit
    output logic s
);

// has a 25-bit catch zone: as only the top 26 bits matter
// mant_result, g, r
logic [100:0] before_shift;
assign before_shift = {result, 25'b0};

// separate signal to record signal after shift
logic [100:0] shifted;
logic [9:0] rshift_amt;

always_comb begin
    // not in a conditional to prevent a latch
    // it's fine only the -ve exp branch uses rshift_amt
    rshift_amt = -allowed_shift;

    // right shifts of more than or equal 26 make all fallen bits sticky
    if(allowed_shift <= -9'sd26) shifted = 101'b0;
    else if(allowed_shift < 9'sb0) shifted = before_shift >> rshift_amt;
    else shifted = before_shift << allowed_shift;

    mant_result = shifted[100:77];
    g = shifted[76];
    r = shifted[75];
    if(allowed_shift <= -9'sd26) s = |result;
    else s = |shifted[74:0];
end


endmodule
