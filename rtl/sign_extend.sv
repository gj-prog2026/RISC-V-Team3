module sign_extend #(
    parameter IMM_WIDTH = 32,
              INSTR_WIDTH = 32
)(
    input logic [2:0] ImmSrc,
    input logic [INSTR_WIDTH-1:7] Instr,
    output logic [IMM_WIDTH-1:0] ImmExt
);

always_comb begin
    case(ImmSrc)
        // I-type
        3'b000: ImmExt = {{21{Instr[31]}}, Instr[30:25], Instr[24:21], Instr[20]};
        // S-type
        3'b001: ImmExt = {{21{Instr[31]}}, Instr[30:25], Instr[11:8], Instr[7]};
        // B-type
        3'b010: ImmExt = {{20{Instr[31]}}, Instr[7], Instr[30:25], Instr[11:8], 1'b0};
        // J-type
        3'b011: ImmExt = {{12{Instr[31]}}, Instr[19:12], Instr[20], Instr[30:25], Instr[24:21], 1'b0};
        // U-type
        3'b100: ImmExt = {Instr[31], Instr[30:20], Instr[19:12], {12{1'b0}}};

        default: ImmExt = 32'b0;
    endcase
end

endmodule
