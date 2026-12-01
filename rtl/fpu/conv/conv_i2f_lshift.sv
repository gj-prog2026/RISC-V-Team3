module conv_i2f_lshift
import fpu_pkg::*;
(
    input logic [DATA_WIDTH-1:0]    a_abs,
    input logic [CONV_LZC_WIDTH-1:0]     lz_est,     // at most off by one, call it an estimate here

    output logic [DATA_WIDTH:0]     shifted
);

assign shifted = {1'b0, a_abs} << lz_est;

endmodule
