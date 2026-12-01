// NOT USED: old copy kept for reference. The CPU uses rtl/ifu.sv instead (see README.md in this folder).
module ifu(
    input logic clk,
    input logic rst,
    input logic PcEnable_F,
    input logic Redirect_E,
    input logic [31:0] PredNextPc_F,
    input logic [31:0] ActualNextPc_E,
    output logic [31:0] Pc_F,
    output logic [31:0] PcPlus4_F,
    output logic [31:0] Instr_F
);

    logic [31:0] PcNext_F;

    assign PcNext_F = Redirect_E ? ActualNextPc_E : PredNextPc_F;
    assign PcPlus4_F = Pc_F + 32'd4;

    Pc_counter pc_inst (
        .clk(clk),
        .rst(rst),
        .Enable(PcEnable_F),
        .PcNext(PcNext_F),
        .PC_out(Pc_F)
    );

    instr_mem imem (
        .addr(Pc_F[8:0]),
        .instr(Instr_F)
    );

endmodule
