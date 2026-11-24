// this module outputs the magnitude of the result
// and a separate sign bit of the result using
// sign_prod and eff_sub as computed by sign_logic.sv
// and an output signal suggesting if result is 0
module add_sub(
    input logic [47:0] prod,
    input logic [74:0] c_al,
    input logic eff_sub,
    input logic sign_prod,
    output logic [75:0] result,
    output logic result_sign,
    output logic result_zero
);

// to keep formatting the same as c_al which has sticky bit in [0]
logic [74:0] prod_al;
assign prod_al = {26'b0, prod, 1'b0};

// one extra bit [75] to store the carry bit; [76] store sign bit
logic [76:0] tmp_result;
logic c_larger;

always_comb begin
    // eff_sub = 1 when the signs of prod and c are different
    tmp_result = eff_sub ? {2'b0, prod_al}-{2'b0, c_al} : {2'b0, prod_al}+{2'b0, c_al};
    c_larger = tmp_result[76];
    
    result = c_larger ? -tmp_result[75:0] : tmp_result[75:0];
    result_sign = sign_prod ^ c_larger;

    // use comparison to assign so that signal can reset
    result_zero = (result == 76'b0);
end

// result_sign logic:
// if c_larger = 1, it has to come from subtraction (two's complement)
// and result_sign = sign of whichever larger value
// c_larger ? sign_c_eff : sign_prod
// = c_larger ? ~sign_prod : sign_prod     (because opposite sign for eff_sub = 1)
// = sign_prod ^ c_larg 
endmodule
