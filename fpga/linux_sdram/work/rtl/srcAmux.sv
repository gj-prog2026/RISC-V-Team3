module srcAmux #(
    parameter WIDTH = 32
)(
    input  logic [1:0]       ALUSrcA,
    input  logic [WIDTH-1:0] RD1, PC,
    output logic [WIDTH-1:0] SrcA
);
always_comb begin
    case (ALUSrcA)
        2'b00:   SrcA = RD1;     // rs1, most instructions
        2'b01:   SrcA = PC;      // auipc: PC + imm
        2'b10:   SrcA = '0;      // lui: 0 + imm
        default: SrcA = RD1;     // unused, fall back to rs1
    endcase
end
endmodule
