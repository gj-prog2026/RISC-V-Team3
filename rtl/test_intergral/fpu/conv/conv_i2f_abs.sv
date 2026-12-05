// this module returns the absolute value of a
// if sa is 1 (i.e. a is signed with sign bit = 1)
module conv_i2f_abs 
import fpu_pkg::*;
(
    input logic [DATA_WIDTH-1:0]    a_inv,
    input logic                     sa,

    output logic [DATA_WIDTH-1:0]   a_abs
);

//note: conv_i2f_sign only outputs inverted a if signed and negative
// and the original a is outputed when not signed or not negative
// so no need to invert a_inv again for sa = 0
// the addition here  => if sa = 1: ~a + 1; else: a
assign a_abs = a_inv + DATA_WIDTH'(sa);   

endmodule
