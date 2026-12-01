//Decode to Execute pipeline register
module pipe_DE #(
    parameter WIDTH = 32
)(
    input  logic             clk,
    input  logic             rst,
    input  logic             en,        //0 = hold (stall)
    input  logic             clr,       //1 = clear to no operation

    //data from Decode
    input  logic [WIDTH-1:0] RD1_D,
    input  logic [WIDTH-1:0] RD2_D,
    input  logic [WIDTH-1:0] PC_D,
    input  logic [WIDTH-1:0] ImmExt_D,
    input  logic [WIDTH-1:0] PCPlus4_D,
    input  logic [4:0]       Rd_D,
    input  logic [4:0]       Rs1_D,
    input  logic [4:0]       Rs2_D,
    input  logic [2:0]       funct3_D,

    //control from Decode
    input  logic             RegWrite_D,
    input  logic [1:0]       ResultSrc_D,
    input  logic             MemWrite_D,
    input  logic             Jump_D,
    input  logic             Branch_D,
    input  logic             Jalr_D,
    input  logic [3:0]       ALUCtrl_D,
    input  logic [1:0]       ALUSrcA_D,
    input  logic             ALUSrcB_D,
    input  logic             FenceI_D,
    input  logic             MduOp_D,       //multiply/divide (RV32M), runs on the MDU

    //branch prediction from Fetch
    input  logic [WIDTH-1:0] PredNextPc_D,   //what Fetch guessed would come next
    input  logic [4:0]       PHT_Index_D,    //which predictor counter was used
    input  logic             Valid_D,        //1 = a real instruction, 0 = bubble

    //data to Execute
    output logic [WIDTH-1:0] RD1_E,
    output logic [WIDTH-1:0] RD2_E,
    output logic [WIDTH-1:0] PC_E,
    output logic [WIDTH-1:0] ImmExt_E,
    output logic [WIDTH-1:0] PCPlus4_E,
    output logic [4:0]       Rd_E,
    output logic [4:0]       Rs1_E,
    output logic [4:0]       Rs2_E,
    output logic [2:0]       funct3_E,

    //control to Execute
    output logic             RegWrite_E,
    output logic [1:0]       ResultSrc_E,
    output logic             MemWrite_E,
    output logic             Jump_E,
    output logic             Branch_E,
    output logic             Jalr_E,
    output logic [3:0]       ALUCtrl_E,
    output logic [1:0]       ALUSrcA_E,
    output logic             ALUSrcB_E,

    output logic             FenceI_E,
  
    //extension A(atomic)
    input  logic [4:0] funct5_D,
    input  logic       LR_D, SC_D, AMO_D,
    output logic [4:0] funct5_E,
    output logic       LR_E, SC_E, AMO_E,
    output logic             MduOp_E,

    //branch prediction to Execute
    output logic [WIDTH-1:0] PredNextPc_E,
    output logic [4:0]       PHT_Index_E,
    output logic             Valid_E
);

//when reseting
always_ff @(posedge clk) begin
    if (rst || clr) begin
        RD1_E       <= '0;
        RD2_E       <= '0;
        PC_E        <= '0;
        ImmExt_E    <= '0;
        PCPlus4_E   <= '0;
        Rd_E        <= '0;
        Rs1_E       <= '0;
        Rs2_E       <= '0;
        funct3_E    <= '0;
        RegWrite_E  <= '0;
        ResultSrc_E <= '0;
        MemWrite_E  <= '0;
        Jump_E      <= '0;
        Branch_E    <= '0;
        Jalr_E      <= '0;
        ALUCtrl_E   <= '0;
        ALUSrcA_E   <= '0;
        ALUSrcB_E   <= '0;
        FenceI_E    <= '0;

        //extension A (atomic)
        funct5_E <= 5'b0;
        LR_E <= 1'b0;
        SC_E <= 1'b0;
        AMO_E <= 1'b0;
        MduOp_E     <= '0;
        PredNextPc_E <= '0;
        PHT_Index_E  <= '0;
        Valid_E      <= 1'b0;      //a cleared slot is a bubble, not a real instruction
    end
    else if (en) begin
        RD1_E       <= RD1_D;
        RD2_E       <= RD2_D;
        PC_E        <= PC_D;
        ImmExt_E    <= ImmExt_D;
        PCPlus4_E   <= PCPlus4_D;
        Rd_E        <= Rd_D;
        Rs1_E       <= Rs1_D;
        Rs2_E       <= Rs2_D;
        funct3_E    <= funct3_D;
        RegWrite_E  <= RegWrite_D;
        ResultSrc_E <= ResultSrc_D;
        MemWrite_E  <= MemWrite_D;
        Jump_E      <= Jump_D;
        Branch_E    <= Branch_D;
        Jalr_E      <= Jalr_D;
        ALUCtrl_E   <= ALUCtrl_D;
        ALUSrcA_E   <= ALUSrcA_D;
        ALUSrcB_E   <= ALUSrcB_D;
        FenceI_E    <= FenceI_D;
      
        //extension A (atomic)
        funct5_E <= funct5_D;
        LR_E <= LR_D;
        SC_E <= SC_D;
        AMO_E <= AMO_D;
        MduOp_E     <= MduOp_D;
        PredNextPc_E <= PredNextPc_D;
        PHT_Index_E  <= PHT_Index_D;
        Valid_E      <= Valid_D;
    end
end
endmodule
