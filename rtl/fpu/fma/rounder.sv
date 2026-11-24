module rounder
import fpu_pkg::*;
#(
    parameter DATA_WIDTH = 32
)(
    input logic signed [9:0] final_exp,
    input rnd_mode_e rnd_mode,

    // from add_sub.sv
    input logic result_sign,
    input logic result_zero,

    // from normaliser.sv
    input logic [23:0] mant_result,
    input logic g,
    input logic r,
    input logic s,

    output logic [DATA_WIDTH-1:0] result,
    // specifically the OF[2], UF[1] and NX[0]
    output logic [2:0] flags
);



endmodule
