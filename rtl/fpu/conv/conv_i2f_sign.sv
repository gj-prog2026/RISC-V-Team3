// this module derives whether the input: a (rs1) needs to be inverted
// so that then we can count the leading zeros
// note: conv_i2f_abs.sv and fpu_lzc.sv follows -> and they run in parallel 
module conv_i2f_sign
import fpu_pkg::*;
(   
    input logic                     is_signed,
    input logic [DATA_WIDTH-1:0]    a,
    
    output logic                    sa, // tells whether the value is negative (need to be signed and MSB = 1)
    output logic [DATA_WIDTH-1:0]   a_inv
);

always_comb begin
    sa = is_signed & a[DATA_WIDTH-1];
    a_inv = sa ? ~a : a;    // return inverted a if signed and negative
end

endmodule
