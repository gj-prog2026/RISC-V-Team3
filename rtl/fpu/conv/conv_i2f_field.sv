// this module produces the guard and sticky bit required for rounding
// it also outputs the mantissa and the exp_fix signal which tells hardware
// if the binary has shifted 1 bit too many
module conv_i2f_field
import fpu_pkg::*;
(
    input logic [DATA_WIDTH:0]      shifted,
    
    output logic                    g,
    output logic                    sticky,   // ORed the r and s bits together
    output logic                    exp_fix,    // bit 32 of shifted -> 1: when shifted 1 bit too much
    output logic [MANT_WIDTH-1:0]   mant
);

// assume RV32: DATA_WIDTH - 2 = 30 ([31] is hidden bit; [32] the exp_fix)
// DATA_WIDTH - 1 - MANT_WIDTH = 31 - 23 = 8 = DATA_WIDTH - 2 - MANT_WIDTH + 1(cu otherwise would have subtracted LSB of mant) 
assign mant = shifted[DATA_WIDTH-2:DATA_WIDTH-1-MANT_WIDTH];
assign exp_fix = shifted[DATA_WIDTH];
assign g = shifted[DATA_WIDTH-1-MANT_WIDTH-1];
assign sticky = |shifted[DATA_WIDTH-1-MANT_WIDTH-2:0];

endmodule
