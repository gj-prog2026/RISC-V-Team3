module fma_decode 
import fpu_pkg::*;
(   input fpu_op        op,
    input logic         op_mod,

    output logic        neg_prod,
    output logic        neg_c,
    output logic [1:0]  op_sel      // op_sel == 00 for FMA (fused instr); 01 for add only; 10 for mul only
);

always_comb begin
    neg_prod = 1'b0;
    neg_c = 1'b0;
    op_sel = 2'b00;

    case(op)
        FMADD: if(op_mod == 1'b1) neg_c = 1'b1; 
        FNMSUB: begin
            neg_prod = 1'b1;
            if(op_mod == 1'b1) neg_c = 1'b1;
        end
        ADD: begin
            op_sel = 2'b01;
            if(op_mod == 1'b1) neg_c = 1'b1;
        end
        MUL: op_sel = 2'b10;
        default: ; 
    endcase
    
end

endmodule
