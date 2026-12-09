// this module checks if there can be a bypass
// i.e. no need to go through the iterations due to special cases
// module is added to allow early-out -> faster speed
module div_special_case
import mdu_pkg::*;
(   
    input logic                  is_rem,
    input logic [DATA_WIDTH-1:0] a,         // divident (not taking abs value)
    input logic [DATA_WIDTH-1:0] abs_a,     // |dividend|
    input logic [DATA_WIDTH-1:0] abs_b,     // |divisor|
    input logic                  b_zero,    // divided by 0 -> return all 1s for quotient always

    output logic is_special,
    output logic [DATA_WIDTH-1:0] special_result
);

always_comb begin
    is_special = 1'b0;
    special_result = '0;
    // return the quotient
    if(~is_rem) begin
        is_special = ((abs_a < abs_b) | b_zero) ? 1'b1 : 1'b0;
        special_result = b_zero ? '1 : '0;
    end
    // return the remainder
    else begin
        is_special = ((abs_a < abs_b) | b_zero) ? 1'b1 : 1'b0;
        special_result = a;     // e.g remainder of 1/3 = 1; 1/0 = 1
    end

end

endmodule
