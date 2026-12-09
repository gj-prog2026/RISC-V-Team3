module mdu_decode 
import mdu_pkg::*;
(
    input mdu_op    op,

    output logic    is_rem,        // to identify ops: REM, REMU
    output logic    a_signed,      // to identify signed op: eg MUL, MULH, MULHSU, DIV, REM
    output logic    b_signed,
    output logic    is_mul,
    output logic    take_high
);

always_comb begin
    is_rem = (op == REM) | (op == REMU);

    // note: MULHSU = signed * unsigned -> so a is signed b is not
    a_signed = (op == MUL) | (op == MULH) | (op == MULHSU) | (op == DIV) | (op == REM);
    b_signed = (op == MUL) | (op == MULH) | (op == DIV) | (op == REM);

    is_mul = (op == MUL) | (op == MULH) | (op == MULHSU) | (op == MULHU);
    take_high = ~(op == MUL);   // didn't specify for multiplier only as divider doesn't use this signal
end

endmodule
