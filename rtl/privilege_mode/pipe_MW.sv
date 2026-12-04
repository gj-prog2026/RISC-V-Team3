//Memory to Writeback pipeline register
module pipe_MW #(
    parameter WIDTH = 32
)(
    input  logic             clk,
    input  logic             rst,
    input  logic             en,        //0 = hold (stall)
    input  logic             clr,       //1 = clear to no operation

    //data from Memory
    input  logic [WIDTH-1:0] ALUResult_M,
    input  logic [WIDTH-1:0] ReadData_M,
    input  logic [WIDTH-1:0] PCPlus4_M,
    input  logic [4:0]       Rd_M,

    //control from Memory
    input  logic             RegWrite_M,
    input  logic [1:0]       ResultSrc_M,

    //data to Writeback
    output logic [WIDTH-1:0] ALUResult_W,
    output logic [WIDTH-1:0] ReadData_W,
    output logic [WIDTH-1:0] PCPlus4_W,
    output logic [4:0]       Rd_W,

    //control to Writeback
    output logic             RegWrite_W,
    output logic [1:0]       ResultSrc_W
);

always_ff @(posedge clk) begin
    if (rst || clr) begin
        ALUResult_W <= '0;
        ReadData_W  <= '0;
        PCPlus4_W   <= '0;
        Rd_W        <= '0;
        RegWrite_W  <= '0;
        ResultSrc_W <= '0;
    end
    else if (en) begin
        ALUResult_W <= ALUResult_M;
        ReadData_W  <= ReadData_M;
        PCPlus4_W   <= PCPlus4_M;
        Rd_W        <= Rd_M;
        RegWrite_W  <= RegWrite_M;
        ResultSrc_W <= ResultSrc_M;
    end
end

endmodule
