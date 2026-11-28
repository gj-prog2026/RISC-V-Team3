// this module produces the result required for rounder to round
// with all bits shifted as much as possible
module fma_normaliser 
import fpu_pkg::*;
(
    input logic signed [EXP_SIGN_WIDTH-1:0] allowed_shift,
    input logic [SUM_WIDTH-1:0]          result,

    // need the hidden bit
    output logic [FULL_MANT_WIDTH-1:0] mant_result,
    output logic   g,     // guard bit
    output logic   r,     // round bit
    output logic   s      // sticky bit
);

// only the top FULL_MANT_WIDTH + 2 bits (mantissa, g, r) matter individually,
// so a right shift of that many or more puts every bit into sticky -> clamp
localparam int CLAMP                  = FULL_MANT_WIDTH + 2;    // 26
localparam int CATCH                  = CLAMP - 1;              // 25: deepest shift the shifter must handle
localparam int SH_WINDOW_WIDTH        = SUM_WIDTH + CATCH;      // 101: width of sum + width of catch zone

// has a 25-bit catch zone: as only the top 26 bits matter
// mant_result, g, r
logic [SH_WINDOW_WIDTH-1:0] before_shift;
assign before_shift = {result, {CATCH{1'b0}}};

// separate signal to record signal after shift
logic [SH_WINDOW_WIDTH-1:0] shifted;
logic [EXP_SIGN_WIDTH-1:0]   rshift_amt;

always_comb begin
    // not in a conditional to prevent a latch
    // it's fine only the -ve exp branch uses rshift_amt
    rshift_amt = -allowed_shift;

    // right shifts of more than or equal 26 make all fallen bits sticky
    if(allowed_shift <= EXP_SIGN_WIDTH'(-CLAMP)) shifted = '0;
    else if(allowed_shift < (EXP_SIGN_WIDTH)'(0)) shifted = before_shift >> rshift_amt;
    else shifted = before_shift << allowed_shift;

    mant_result = shifted[SH_WINDOW_WIDTH-1: SH_WINDOW_WIDTH-FULL_MANT_WIDTH];
    g = shifted[SH_WINDOW_WIDTH - FULL_MANT_WIDTH -1];
    r = shifted[SH_WINDOW_WIDTH - FULL_MANT_WIDTH -2];
    if(allowed_shift <= EXP_SIGN_WIDTH'(-CLAMP)) s = |result;
    else s = |shifted[(SH_WINDOW_WIDTH - FULL_MANT_WIDTH -3):0];
end


endmodule
