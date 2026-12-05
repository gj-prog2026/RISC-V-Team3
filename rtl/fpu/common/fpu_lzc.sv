// this module outputs the number of leading 0
module fpu_lzc
import fpu_pkg::*;
#(  //defaults
    parameter WIDTH            = SUM_WIDTH,
    parameter  int Z_CNT_WIDTH = $clog2(WIDTH+1)
)
(
    input logic [WIDTH-1:0] result,
    output logic [Z_CNT_WIDTH-1:0] lead_zero
);

always_comb begin
    lead_zero = {Z_CNT_WIDTH{1'b0}};
    for (int i = WIDTH - 1 ; i >= 0; i--) begin
        if(result[i]) break;
        else lead_zero = lead_zero + (Z_CNT_WIDTH)'(1);     // (___)'(_) achieves size cast
    end
end

endmodule
