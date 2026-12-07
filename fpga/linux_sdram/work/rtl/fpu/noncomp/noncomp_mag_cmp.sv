// this module compares the magnitudes of a and b
// with inputs mag_a and mag_b of 31-bit
// sliced at bit 30 when instantiating it
module noncomp_mag_cmp
import fpu_pkg::*;
(   
    // floating point numbers are in sign-magnitude form
    // so no need to do any conversions
    input logic [DATA_WIDTH-2:0]    mag_a,
    input logic [DATA_WIDTH-2:0]    mag_b,

    output logic    mag_lt,     // |a| < |b|
    output logic    mag_eq      // |a| == |b|
);


always_comb begin
    mag_lt = (mag_a < mag_b);
    mag_eq = (mag_a == mag_b);
end

endmodule
