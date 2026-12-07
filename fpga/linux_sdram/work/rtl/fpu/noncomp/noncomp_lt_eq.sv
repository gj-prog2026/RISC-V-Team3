module noncomp_lt_eq
import fpu_pkg::*;
(
    input logic sa,
    input logic sb,
    input logic mag_lt,
    input logic mag_eq,
    input logic both_zero,  // -0 and +0 are considered equal in the spec

    output logic lt,
    output logic eq
);

always_comb begin
    eq = (sa & sb & mag_eq) | (~sa & ~sb & mag_eq) | both_zero;

    // cases where a < b:
    // 1. mag_a < mag_b & a, b both +ve
    // 2. mag_a > mag_b & a, b both -ve -> note: mag_lt is < so ~mag_lt is >=, hence need to ~eq
    // 3. a -ve and b +ve (but -0 == +0 so remove both_zero case)
    lt = (mag_lt & ~sa & ~sb) | (~mag_lt & sa & sb & ~eq) | (sa & ~sb & ~both_zero);
    
end

endmodule
