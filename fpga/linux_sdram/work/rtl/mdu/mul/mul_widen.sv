module mul_widen
import mdu_pkg::*;
(
    input logic [DATA_WIDTH-1:0]     in,
    input logic                      in_signed,
    output logic [EXT_WIDTH-1:0]     out
);

logic neg;

always_comb begin
    if(in[DATA_WIDTH-1] & in_signed) neg = 1'b1;
    else neg = 1'b0;
    out = {neg, in};
end

endmodule
