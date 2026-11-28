module divsqrt_sign_logic (
    input logic sa,
    input logic sb,
    input logic is_sqrt,
    output logic sign_result
);

always_comb begin
    // a sqrt number is always positive: 
    // case of -0 handled by special_logic so can hardcode sign_result here
    if(is_sqrt) sign_result = 1'b0;
    else sign_result = sa ^ sb;
end


endmodule
