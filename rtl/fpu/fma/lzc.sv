// this module outputs the number of leading 0
module lzc
import fpu_pkg::*;
(
    input logic [SUM_WIDTH-1:0] result,
    output logic [LZC_WIDTH-1:0] lead_zero
);

always_comb begin
    lead_zero = {LZC_WIDTH{1'b0}};
    for (int i = SUM_WIDTH - 1 ; i >= 0; i--) begin
        if(result[i]) break;
        else lead_zero = lead_zero + (LZC_WIDTH)'(1);     // (___)'(_) achieves size cast
    end
end

endmodule
