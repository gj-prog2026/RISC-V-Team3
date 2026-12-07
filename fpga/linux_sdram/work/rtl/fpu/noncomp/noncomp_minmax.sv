// this module identifies the result
// from fmin/fmax
module noncomp_minmax
import fpu_pkg::*;
(
    input logic lt,
    input logic any_snan,
    input logic nan_a,
    input logic nan_b,
    input logic both_zero,
    input logic is_max,     // use funct3[0] -> 00"1": max; 00"0": min
    input logic [DATA_WIDTH-1:0]    a,
    input logic [DATA_WIDTH-1:0]    b,

    output logic nv,
    output logic [DATA_WIDTH-1:0]   minmax_result
);

// helper signal
// gives an overall condition of return a for MIN operation
logic pick_a;
assign pick_a =  lt | (both_zero & a[31]);

always_comb begin
    nv = any_snan;

    if((nan_a & nan_b) | nv) minmax_result = CANON_NAN;
    else if(nan_a) minmax_result = b;
    else if(nan_b) minmax_result = a;
    else begin
        if(is_max) minmax_result = ~pick_a ? a : b;
        else minmax_result = pick_a ? a : b; 
    end
end

endmodule
