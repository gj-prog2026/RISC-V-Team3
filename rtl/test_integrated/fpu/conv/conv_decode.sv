module conv_decode
import fpu_pkg::*;
(
    input fpu_op    op,
    input logic     op_mod,

    output logic    is_signed,
    output logic    is_f2i
);

always_comb begin
    is_f2i = (op == F2I);
    is_signed = ~op_mod;
end

endmodule
