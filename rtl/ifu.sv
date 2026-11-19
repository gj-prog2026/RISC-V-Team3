// Instruction Fetch Unit (IFU) for the existing single-cycle CPU.
module ifu #(
    input  logic        clk,
    input  logic        rst,
    input  logic [1:0]  PCsrc,
    input  logic [31:0] ImmOp,
    input  logic [31:0] ALUResult,
    output logic [31:0] PC,
    output logic [31:0] instr,
    output logic [31:0] PCPlus4
);

    Pc_counter # PC_inst (
        .clk(clk),
        .rst(rst),
        .PCsrc(PCsrc),
        .ImmOp(ImmOp),
        .ALUResult(ALUResult),
        .PC_out(PC),
        .PCPlus4(PCPlus4)
    );

    // Existing instr_mem is a 512-byte, byte-addressed ROM.
    instr_mem imem (
        .addr(PC[8:0]),
        .instr(instr)
    );

endmodule
