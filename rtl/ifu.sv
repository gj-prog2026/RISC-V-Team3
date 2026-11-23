module ifu(
    input  logic clk,
    input  logic rst,
    input  logic StallF,
    input  logic [1:0]  PCsrc,
    input  logic [31:0] PCTargetE,
    input  logic [31:0] ALUResultE,
    output logic [31:0] PC,
    output logic [31:0] instr,
    output logic [31:0] PCPlus4
);

    Pc_counter PC_inst (
        .clk(clk),
        .rst(rst),
        .StallF(StallF),
        .PCsrc(PCsrc),
        .PCTargetE(PCTargetE),
        .ALUResult(ALUResultE),
        .PC_out(PC),
        .PCPlus4(PCPlus4)
    );

    instr_mem imem (
        .addr(PC[8:0]),
        .instr(instr)
    );

endmodule
