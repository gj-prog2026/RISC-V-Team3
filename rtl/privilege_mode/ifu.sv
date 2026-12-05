module ifu(
    input  logic        clk,
    input  logic        rst,
    input  logic        StallF,
    input  logic        InstrRead,
    input  logic        Redirect_E,       //Execute found a wrong prediction
    input  logic [31:0] PredNextPc_F,     //predictor's guess for the next PC
    input  logic [31:0] ActualNextPc_E,   //correct next PC, used on a redirect
    output logic [31:0] PC,
    output logic [31:0] instr,
    output logic [31:0] PCPlus4
);
    logic [31:0] PcNext;

    assign PcNext  = Redirect_E ? ActualNextPc_E : PredNextPc_F;
    assign PCPlus4 = PC + 32'd4;

    pc_counter PC_inst (
        .clk    (clk),
        .rst    (rst),
        .Enable (~StallF),
        .PcNext (PcNext),
        .PC_out (PC)
    );

    instr_mem imem (
        .ReadEnable (InstrRead),
        .addr       (PC[8:0]),
        .instr      (instr)
    );
endmodule
