// this module shifts the mantissa c 
// according to the number of shifts needed
// as calculated by exp_compare.sv
module fma_align_shifter 
import fpu_pkg::*;
(
    input logic [SHAMT_WIDTH-1:0]     shamt,
    input logic [FULL_MANT_WIDTH-1:0] mant_c,
    // c_aligned abbreviation
    output logic [WINDOW_WIDTH-1:0]   c_al 
);

logic [2*WINDOW_WIDTH-1:0] total_tmp;
logic [WINDOW_WIDTH-1:0] tmp;
logic sticky;
assign total_tmp = {mant_c, {(WINDOW_WIDTH-FULL_MANT_WIDTH){1'b0}}, {WINDOW_WIDTH{1'b0}}};

always_comb begin
    {c_al, tmp} = total_tmp >> shamt;
    sticky = |tmp;
    c_al[0] = sticky | c_al[0];
end

endmodule
