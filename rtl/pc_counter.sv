module Pc_counter #(
    parameter RESET_PC = 32'h0000_0000
)(
    input  logic        clk,
    input  logic        rst,
    input  logic [1:0]  PCsrc,
    input  logic [31:0] ImmOp,
    input  logic [31:0] ALUResult,
    output logic [31:0] PC_out,
    output logic [31:0] PCPlus4
);
    logic [31:0] pc_reg = RESET_PC;
    logic [31:0] pc_inc;
    logic [31:0] pc_branch;
    logic [31:0] pc_jalr;
    logic [31:0] pc_next;

    always_ff @(posedge clk) begin
        if (rst)
            pc_reg <= RESET_PC;
        else
            pc_reg <= pc_next;
    end

    pc_inc    = pc_reg + 32'd4;
    pc_branch = pc_reg + ImmOp;
    pc_jalr   = {ALUResult[31:1], 1'b0};

    PCmux # pcmux(
        .pcsrc(PCsrc),
        .pcplus4(pc_inc),
        .pctarget(pc_branch),
        .aluresult(pc_jalr),
        .pcnext(pc_next)
    );

    assign PC_out = pc_reg;
    assign PCPlus4 = pc_inc;
endmodule
