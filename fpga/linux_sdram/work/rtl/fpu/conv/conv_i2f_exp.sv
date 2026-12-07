module conv_i2f_exp
import fpu_pkg::*;
(   
    input logic [CONV_LZC_WIDTH-1:0]    lz_est,

    output logic [EXP_WIDTH-1:0]        exp_est
);

// IEEE 754 made the convention that the 8 bits in floating point binary are unsigned
// so a bias is needed to reach the -ve powers (from -126 to 127): true exp = exp field - 127
// now to reverse this, it's 127 + true exp
// leading 1 of |a| sits at bit p = (DATA_WIDTH-1) - lz, so |a| = 1.xxx * 2^p
// exp field = bias + p = (bias + DATA_WIDTH-1) - lz = CONV_EXP_OFFSET - lz
assign exp_est = CONV_EXP_OFFSET - EXP_WIDTH'(lz_est);

endmodule
