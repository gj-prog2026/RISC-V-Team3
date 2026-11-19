module sign_extend #(
    parameter IMM_WIDTH = 32,
              INSTR_WIDTH = 32
)(
    input logic [2:0] ImmSrc_D,
    /* verilator lint_off UNUSED */
    input logic [INSTR_WIDTH-1:7] Instr_D,
    /* verilator lint_on UNUSED */
    output logic [IMM_WIDTH-1:0] ImmExt_D
);

always_comb begin
    case(ImmSrc_D)
        // I-type
        3'b000: ImmExt_D = {{21{Instr_D[31]}}, Instr_D[30:25], Instr_D[24:21], Instr_D[20]};
        // S-type
        3'b001: ImmExt_D = {{21{Instr_D[31]}}, Instr_D[30:25], Instr_D[11:8], Instr_D[7]};
        // B-type
        3'b010: ImmExt_D = {{20{Instr_D[31]}}, Instr_D[7], Instr_D[30:25], Instr_D[11:8], 1'b0};
        // J-type
        3'b011: ImmExt_D = {{12{Instr_D[31]}}, Instr_D[19:12], Instr_D[20], Instr_D[30:25], Instr_D[24:21], 1'b0};
        // U-type
        3'b100: ImmExt_D = {Instr_D[31], Instr_D[30:20], Instr_D[19:12], {12{1'b0}}};

        default: ImmExt_D = 32'b0;
    endcase
end

endmodule
