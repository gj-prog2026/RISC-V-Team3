module pc_counter #(
    parameter RESET_PC = 32'hBFC0_0000
)(
    input  logic clk,
    input  logic rst,
    input  logic StallF,
    input  logic [1:0] PCsrc,
    input  logic [31:0] PCTargetE, // PCTargetE = PcE + ImmOpExtE, so it should not use the current PC. Need the value from Execute Stage.
    input  logic [31:0] ALUResult,
    output logic [31:0] PC_out,
    output logic [31:0] PCPlus4
);
    logic [31:0] pc_reg = RESET_PC;
    logic [31:0] pc_inc;
    logic [31:0] pc_jalr;
    logic [31:0] pc_next;

    always_ff @(posedge clk) begin
        if (rst)
            pc_reg <= RESET_PC;
        else if(! StallF)
            pc_reg <= pc_next;
    end

    assign pc_inc = pc_reg + 32'd4;
    assign pc_jalr = {ALUResult[31:1], 1'b0};

    pc_mux pcmux(
        .pcsrc(PCsrc),
        .pcplus4(pc_inc),
        .pctarget(PCTargetE),
        .aluresult(pc_jalr),
        .pcnext(pc_next)
    );

    assign PC_out = pc_reg;
    assign PCPlus4 = pc_inc;
endmodule
