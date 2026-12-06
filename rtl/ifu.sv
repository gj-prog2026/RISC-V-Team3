module ifu(
    input  logic        clk,
    input  logic        rst,
    input  logic        StallF,
    input  logic        Redirect_E,       //Execute found a wrong prediction (or a fence.i)
    input  logic [31:0] PredNextPc_F,     //predictor's guess for the next PC
    input  logic [31:0] ActualNextPc_E,   //correct next PC, used on a redirect
    input  logic [31:0] RamInstr,         //instr from ram at PC (through the i-cache)
    input  logic [31:0] FetchPA,          //physical address of PC (from the mmu, = PC when translation is off)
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

    logic [31:0] rom_instr;

    instr_mem #(.ADDRESS_WIDTH(12)) imem (
        .addr  (FetchPA[11:0]),
        .instr (rom_instr)
    );

    //boot rom is 0xBFC00000 - 0xBFC00FFF, anything else comes from ram
    assign instr = (FetchPA[31:12] == 20'hBFC00) ? rom_instr : RamInstr;
endmodule
