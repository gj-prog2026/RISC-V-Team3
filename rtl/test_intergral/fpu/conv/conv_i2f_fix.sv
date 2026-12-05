// this module receives the exp_fix signal from conv_i2f_field
// and it adjusts exp if that was the case
// the formula in i2f_exp: exp field (est) = bias + p = (bias + DATA_WIDTH-1) - lz = CONV_EXP_OFFSET - lz
// because this would subtract 1 too many -> need to add it back
module conv_i2f_fix
import fpu_pkg::*;
(
    input logic                     exp_fix,    // 1: when there is 1 bit shifted too much
    input logic [EXP_WIDTH-1:0]     exp_est,

    output logic [EXP_WIDTH-1:0]    exp
);

assign exp = exp_fix ? exp_est + EXP_WIDTH'(1) : exp_est;

endmodule
