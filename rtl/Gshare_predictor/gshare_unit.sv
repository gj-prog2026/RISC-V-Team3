module gshare_unit (
    input logic clk,
    input logic rst,
    input logic [31:0] Pc_F,
    input logic ResolveValid_E,
    input logic Branch_E,
    input logic Jump_E,
    input logic Jalr_E,
    input logic [1:0] PcSrc_E,
    input logic [31:0] Pc_E,
    input logic [31:0] PcTarget_E,
    input logic [31:0] AluResult_E,
    input logic [4:0] PHT_Index_E,
    input logic [31:0] PredNextPc_E,
    output logic [4:0] PHT_Index_F,
    output logic GshareTaken_F,
    output logic BTBHit_F,
    output logic [31:0] BTBTarget_F,
    output logic PredTaken_F,
    output logic [31:0] PredNextPc_F,
    output logic ActualTaken_E,
    output logic [31:0] ActualNextPc_E,
    output logic Redirect_E
);
    
    logic BTBConditional_F;
    logic ControlFlow_E;
    logic UpdateValid_E, BTBUpdateValid_E;
    logic [31:0] Target_E;

    assign ControlFlow_E = Branch_E || Jump_E || Jalr_E;
    assign ActualTaken_E = ControlFlow_E && ((PcSrc_E == 2'b01) || (PcSrc_E == 2'b10));
    assign Target_E = Jalr_E ? {AluResult_E[31:1], 1'b0} : PcTarget_E;
    assign ActualNextPc_E = ActualTaken_E ? Target_E : (Pc_E + 32'd4);
    assign UpdateValid_E = !rst && ResolveValid_E && Branch_E;
    assign BTBUpdateValid_E = !rst && ResolveValid_E && ControlFlow_E;

    gshare_logic gshare_logic (
        .clk(clk),
        .rst(rst),
        .Pc_F(Pc_F),
        .UpdateValid_E(UpdateValid_E),
        .ActualTaken_E(ActualTaken_E),
        .PHT_Index_E(PHT_Index_E),
        .PHT_Index_F(PHT_Index_F),

        .PredTaken_F(GshareTaken_F)
    );

    branch_target_buffer branch_target_buffer (
        .clk(clk),
        .rst(rst),
        .Pc_F(Pc_F),
        .Pc_E(Pc_E),
        .UpdateValid_E(BTBUpdateValid_E),
        .Target_E(Target_E),
        .Branch_E(Branch_E),

        .BTBHit_F(BTBHit_F),
        .BTBTarget_F(BTBTarget_F),
        .BTBConditional_F(BTBConditional_F)
    );

    assign PredTaken_F = BTBHit_F && (!BTBConditional_F || GshareTaken_F);
    assign PredNextPc_F = PredTaken_F ? BTBTarget_F : (Pc_F + 32'd4);
    assign Redirect_E = !rst && ResolveValid_E && (PredNextPc_E != ActualNextPc_E);

endmodule
