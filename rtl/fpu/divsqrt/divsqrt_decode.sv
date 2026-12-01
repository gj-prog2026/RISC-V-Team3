module divsqrt_decode
import fpu_pkg::*;
(
    input fpu_op     op,
    output logic     is_sqrt
);

always_comb begin
    if(op == SQRT) is_sqrt = 1'b1;
    else is_sqrt = 1'b0;
end 

endmodule
