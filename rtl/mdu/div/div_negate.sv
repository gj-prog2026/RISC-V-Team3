module div_negate
import mdu_pkg::*;
(
    input logic [DATA_WIDTH-1:0]    in,
    input logic                     neg,

    output logic [DATA_WIDTH-1:0]   out
);

always_comb begin
    if(neg) out = ('1 ^ (in)) + DATA_WIDTH'(1);
    else out = in;
end

endmodule
