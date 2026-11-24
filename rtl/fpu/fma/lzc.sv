// this module outputs the number of leading 0
module lzc (
    input logic [75:0] result,
    output logic [6:0] lead_zero
);

always_comb begin
    lead_zero = 7'b0;
    for (int i = 75; i >= 0; i--) begin
        if(result[i]) break;
        else lead_zero = lead_zero + 7'b1;
    end
end

endmodule
