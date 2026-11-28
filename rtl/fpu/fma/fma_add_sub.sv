// this module outputs the magnitude of the result
// and a separate sign bit of the result using
// sign_prod and eff_sub as computed by sign_logic.sv
// and an output signal suggesting if result is 0
module fma_add_sub
import fpu_pkg::*;
(
    input logic [PROD_WIDTH-1:0] prod,
    input logic [WINDOW_WIDTH-1:0] c_al,
    input logic eff_sub,
    input logic sign_prod,
    output logic [SUM_WIDTH-1:0] result,
    output logic result_sign,
    output logic result_zero
);

// to keep formatting the same as c_al which has sticky bit in [0]
logic [WINDOW_WIDTH-1:0] prod_al;
assign prod_al = {{(WINDOW_WIDTH-PROD_WIDTH-1){1'b0}}, prod, 1'b0};

// one extra bit to store the carry bit; another extra bit stores sign bit
logic [SUM_WIDTH:0] tmp_result;
logic c_larger;

always_comb begin
    // eff_sub = 1 when the signs of prod and c are different
    tmp_result = eff_sub ? {2'b0, prod_al}-{2'b0, c_al} : {2'b0, prod_al}+{2'b0, c_al};
    c_larger = tmp_result[SUM_WIDTH];

    result = c_larger ? -tmp_result[SUM_WIDTH-1:0] : tmp_result[SUM_WIDTH-1:0];
    result_sign = sign_prod ^ c_larger;

    // use comparison to assign so that signal can reset
    result_zero = ~|result;
end

// result_sign logic:
// if c_larger = 1, it has to come from subtraction (two's complement)
// and result_sign = sign of whichever larger value
// c_larger ? sign_c_eff : sign_prod
// = c_larger ? ~sign_prod : sign_prod     (because opposite sign for eff_sub = 1)
// = sign_prod ^ c_larger 
endmodule
