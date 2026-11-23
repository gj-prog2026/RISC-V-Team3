module unpack 
import fpu_pkg::*;
#(
    parameter MANT_WIDTH = 23,
              EXP_WIDTH = 8,
              DATA_WIDTH = 32
)(
    input logic [DATA_WIDTH-1:0] val,
    // the mantissa has the hidden bit
    // attached as the MSB
    output logic [MANT_WIDTH:0] mant,
    output logic [EXP_WIDTH-1:0] exp,
    output logic sign,
    output fp_class_t class_bits
);

always_comb begin
    sign = val[31];
    exp  = val[30:23] == 8'b0 ? 8'b1 : val[30:23];
    // if exp is all 0, number is either subnormal or 0
    // either case the hidden bit is 1'b0 when exp is all 0 and 1 otherwise
    // use raw field val[30:23] here as exp has obtained a value
    mant = {(val[30:23] != 8'b0), val[22:0]};

    class_bits.is_zero = (val[30:23] == 8'b0) & (val[22:0] == 23'b0);
    class_bits.is_inf  = (val[30:23] == 8'hff) & (val[22:0] == 23'b0);
    class_bits.is_nan  = (val[30:23] == 8'hff) & (val[22:0] != 23'b0);
    class_bits.is_qnan = class_bits.is_nan & (val[22] == 1'b1); 
    class_bits.is_snan = class_bits.is_nan & (val[22] == 1'b0);

end

endmodule
