// fclass always have 10-bit one-hot encoding
// regardless of RV32 or RV64
module noncomp_classify 
import fpu_pkg::*;
(
    input fp_class_t    a_class,
    input logic         sa,
    output logic [9:0]  mask   // refer to the 10-bit one-hot mask
);

always_comb begin
    mask = '0;
    if(a_class.is_inf & sa) mask[0] = 1'b1;
    else if(a_class.is_normal & sa) mask[1] = 1'b1;
    else if(a_class.is_subnormal & sa) mask[2] = 1'b1;
    else if(a_class.is_zero & sa) mask[3] = 1'b1;
    else if(a_class.is_zero & (~sa)) mask[4] = 1'b1;
    else if(a_class.is_subnormal & (~sa)) mask[5] = 1'b1;
    else if(a_class.is_normal & (~sa)) mask[6] = 1'b1;
    else if(a_class.is_inf & (~sa)) mask[7] = 1'b1;
    else if(a_class.is_snan) mask[8] = 1'b1;
    else if(a_class.is_qnan) mask[9] = 1'b1;
end

endmodule
