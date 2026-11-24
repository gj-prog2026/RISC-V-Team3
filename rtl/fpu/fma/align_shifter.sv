// this module shifts the mantissa c 
// according to the number of shifts needed
// as calculated by exp_compare.sv
module align_shifter #(
    parameter OUT_WIDTH = 75
)(
    input logic [6:0] shamt,
    input logic [23:0] mant_c,
    // c_aligned abbreviation
    output logic [OUT_WIDTH-1:0] c_al 
);

logic [149:0] total_tmp;
logic [74:0] tmp;
logic sticky;
assign total_tmp = {mant_c, {51'b0}, {75'b0}};

always_comb begin
    {c_al, tmp} = total_tmp >> shamt;
    sticky = |tmp;
    c_al[0] = sticky | c_al[0];
end

endmodule
