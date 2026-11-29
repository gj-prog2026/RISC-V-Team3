// this module outputs the exponent of the 
// final result for div or sqrt

// div needs to -1 from exp when mant_a < mant_b
// note: the sqrt exp needs to be divided by 2
// and non-integer exponents not allowed -> need to divide even exp
// to convert odd to even exp -> needs pre_shift_sel.sv
module divsqrt_exp_unit
import fpu_pkg::*;
(
    input logic      is_sqrt,
    input logic      pre_shift_sel,     // signal from pre_shift_sel.sv: 1 if needs to preshift mant
    input logic signed [EXP_SIGN_WIDTH-1:0]  ea,
    input logic signed [EXP_SIGN_WIDTH-1:0]  eb,

    output logic signed [EXP_SIGN_WIDTH-1:0] exp_base
);

always_comb begin
    if(~is_sqrt) exp_base = pre_shift_sel ? ea - eb + 'sd127 - 1 : ea - eb + 'sd127;
    else begin
        exp_base = pre_shift_sel ? ((ea - 'sd127 - 1)/ 2) + 127:
                                     ((ea - 'sd127)/ 2) + 127;
    end

end

endmodule
