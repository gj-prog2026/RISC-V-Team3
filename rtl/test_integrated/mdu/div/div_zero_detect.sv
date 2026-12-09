module div_zero_detect
import mdu_pkg::*;
(
    input logic [DATA_WIDTH-1:0]    b,
    output logic                    b_zero
);

assign b_zero = (b == '0);

endmodule
