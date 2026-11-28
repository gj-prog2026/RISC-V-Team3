module branch_target_buffer(
    input logic clk,
    input logic rst,
    input logic [31:0] Pc_F,
    input logic [31:0] Pc_E,
    input logic UpdateValid_E,
    input logic [31:0] Target_E,
    input logic Branch_E,
    output logic BTBHit_F,
    output logic [31:0] BTBTarget_F,
    output logic BTBConditional_F
);

    logic BTB_Valid [0:31];
    logic [31:0] BTB_Tag [0:31];
    logic [31:0] BTB_Target [0:31];
    logic BTB_Conditional [0:31];
    logic [4:0] btb_index_f, btb_index_e;
    logic [4:0] btb_tag_f, btb_tag_e;

    assign btb_index_f = Pc_F[6:2];
    assign btb_index_e = Pc_E[6:2];
    assign btb_tag_f = Pc_F[31:7];
    assign btb_tag_e = Pc_E[31:7];
    assign BTBHit_F = BTB_Valid[btb_index_f] && (BTB_Tag[btb_index_f] == btb_tag_f);
    assign BTBTarget_F = BTBHit_F ? BTB_Target[btb_index_f] : 32'd0;
    assign BTBConditional_F = BTBHit_F && BTB_Conditional[btb_index_f];

    always_ff @(posedge clk) begin
        if (rst) begin
            for (int i = 0; i < BTB_ENTRIES; i = i + 1) begin
                BTB_Valid[i] <= 1'b0;
                BTB_Tag[i] <= '0;
                BTB_Target[i] <= 32'd0;
                BTB_Conditional[i] <= 1'b0;
            end
        end
        else if (UpdateValid_E) begin
            BTB_Valid[indebtb_index_ex_e] <= 1'b1;
            BTB_Tag[btb_index_e] <= btb_tag_e;
            BTB_Target[btb_index_e] <= Target_E;
            BTB_Conditional[btb_index_e] <= Branch_E;
        end
    end

endmodule
