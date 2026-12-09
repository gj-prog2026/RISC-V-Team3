//Fetch to Decode pipeline register
module pipe_FD #(
    parameter WIDTH = 32
)(
    input  logic             clk,
    input  logic             rst,
    input  logic             en,        //0 = hold (stall)
    input  logic             clr,       //1 = clear to no operation

    input  logic [WIDTH-1:0] Instr_F,
    input  logic [WIDTH-1:0] PC_F,
    input  logic [WIDTH-1:0] PCPlus4_F,
    input  logic [WIDTH-1:0] PredNextPc_F,   //what Fetch guessed would come next
    input  logic [4:0]       PHT_Index_F,    //which predictor counter was used
    input  logic             Valid_F,        //1 = a real instruction
    input  logic             FetchFault_F,

    output logic [WIDTH-1:0] Instr_D,
    output logic [WIDTH-1:0] PC_D,
    output logic [WIDTH-1:0] PCPlus4_D,
    output logic [WIDTH-1:0] PredNextPc_D,
    output logic [4:0]       PHT_Index_D,
    output logic             Valid_D,
    output logic             FetchFault_D
);

always_ff @(posedge clk) begin
    if (rst || clr) begin
        Instr_D      <= '0;
        PC_D         <= '0;
        PCPlus4_D    <= '0;
        PredNextPc_D <= '0;
        PHT_Index_D  <= '0;
        Valid_D      <= 1'b0;       //a flushed slot is not a real instruction
        FetchFault_D <= 1'b0;
    end
    else if (en) begin
        Instr_D      <= Instr_F;
        PC_D         <= PC_F;
        PCPlus4_D    <= PCPlus4_F;
        PredNextPc_D <= PredNextPc_F;
        PHT_Index_D  <= PHT_Index_F;
        Valid_D      <= Valid_F;
        FetchFault_D <= FetchFault_F;
    end
end

endmodule
