module ifu(
    input  logic clk,
    input  logic rst,
    input  logic StallF,
    input  logic [1:0]  PCsrc,
    input  logic [31:0] PCTargetE,
    input  logic [31:0] ALUResultE,
    input  logic [31:0] RamInstr,   //instr from ram at PC
    output logic [31:0] PC,
    output logic [31:0] instr,
    output logic [31:0] PCPlus4
);

    pc_counter PC_inst (
        .clk(clk),
        .rst(rst),
        .StallF(StallF),
        .PCsrc(PCsrc),
        .PCTargetE(PCTargetE),
        .ALUResult(ALUResultE),
        .PC_out(PC),
        .PCPlus4(PCPlus4)
    );

    logic [31:0] rom_instr;

    instr_mem imem (
        .addr(PC[8:0]),
        .instr(rom_instr)
    );

    //boot rom is 0xBFC00000 - 0xBFC00FFF, anything else comes from ram
    assign instr = (PC[31:12] == 20'hBFC00) ? rom_instr : RamInstr;

endmodule
