module noncomp_decode
import fpu_pkg::*;
(
    input fpu_op          op,
    input rnd_mode_e      rnd_mode,

    output noncomp_sel_e  op_sel,
    output logic [2:0]    funct3
);

always_comb begin
    funct3 = rnd_mode;
    case(op)
        SGNJ: op_sel = NC_SGNJ;
        MINMAX: op_sel = NC_MINMAX;
        CMP: op_sel = NC_CMP;
        CLASSIFY: op_sel = NC_CLASS;
        default: op_sel = NC_SGNJ;    // since sign injection doesn't raise any flags -> safe default
    endcase
end

endmodule
