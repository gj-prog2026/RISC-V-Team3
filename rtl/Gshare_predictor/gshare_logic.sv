module gshare_logic(
    input logic clk,
    input logic rst,
    input logic [31:0] Pc_F,
    input logic UpdateValid_E,
    input logic ActualTaken_E,
    input logic [4:0] PHT_Index_E,
    output logic [4:0] PHT_Index_F,
    output logic PredTaken_F
);

    logic [4:0] GHR = 5'b0;
    logic [4:0] index;
    logic [1:0] PHT [0:31];
    assign PHT_Index_F = Pc_F[6:2] ^ GHR;
    assign PredTaken_F = PHT[PHT_Index_F][1];


    always_ff @(posedge clk) begin
        if(rst)
            GHR <= 5'b0;
        
        else if (UpdateValid_E)
            GHR <= {GHR[3:0],ActualTaken_E};
    end

    always_ff @(posedge clk) begin
    if (rst)
        for (int i = 0; i < 32; i = i + 1)
            PHT[i] <= 2'b01;

    else if (UpdateValid_E) begin
        if (ActualTaken_E && (PHT[PHT_Index_E] != 2'b11))
            PHT[PHT_Index_E] <= PHT[PHT_Index_E] + 2'b01;

        else if (!ActualTaken_E && (PHT[PHT_Index_E] != 2'b00))
            PHT[PHT_Index_E] <= PHT[PHT_Index_E] - 2'b01;
        end
    end
        


endmodule
