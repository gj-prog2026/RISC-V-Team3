module conv_f2i_early
import fpu_pkg::*;
(
    input logic         shamt_neg,      // from conv_f2i_shamt.sv: means required shift is out of range
    input fp_class_t    class_a,
    input logic         sa,

    output logic        early_nv,
    output logic        sat_low
);

// this indicates whether the number needs to be saturated
assign early_nv = class_a.is_inf | class_a.is_nan | shamt_neg;

// this indicates the direction of saturation: if sat_low = 1 -> saturate to 0 /32'h8000_0000 (signed)
// else saturate to 32'h7FFF_FFFF for signed and 0xFFFF_FFFF for unsigned
assign sat_low = sa & ~class_a.is_nan;  // is_nan overrides the sign in determining the direction (always sat high)


endmodule
