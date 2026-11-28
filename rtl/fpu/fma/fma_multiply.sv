module fma_multiply
import fpu_pkg::*;
(
    input logic [FULL_MANT_WIDTH-1:0]  mant_a,
    input logic [FULL_MANT_WIDTH-1:0]  mant_b,
    output logic [PROD_WIDTH-1:0]      prod
);

assign prod = mant_a * mant_b;

endmodule
