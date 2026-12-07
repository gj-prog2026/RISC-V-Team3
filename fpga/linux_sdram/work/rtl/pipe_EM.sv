//Execute to Memory pipeline register
module pipe_EM #(
    parameter WIDTH = 32
)(
    input  logic             clk,
    input  logic             rst,
    input  logic             en,        //0 = hold (stall)
    input  logic             clr,       //1 = clear to no operation

    //data from Execute
    input  logic [WIDTH-1:0] ALUResult_E,
    input  logic [WIDTH-1:0] WriteData_E,
    input  logic [WIDTH-1:0] PCPlus4_E,
    input  logic [4:0]       Rd_E,
    input  logic [2:0]       funct3_E,

    //control from Execute
    input  logic             RegWrite_E,
    input  logic [1:0]       ResultSrc_E,
    input  logic             MemWrite_E,

    //data to Memory
    output logic [WIDTH-1:0] ALUResult_M,
    output logic [WIDTH-1:0] WriteData_M,
    output logic [WIDTH-1:0] PCPlus4_M,
    output logic [4:0]       Rd_M,
    output logic [2:0]       funct3_M,

    //control to Memory
    output logic             RegWrite_M,
    output logic [1:0]       ResultSrc_M,
    output logic             MemWrite_M,

    //extension A (atomic)
    input  logic [4:0]       funct5_E,
    input  logic             LR_E, SC_E, AMO_E,
    output logic [4:0]       funct5_M,
    output logic             LR_M, SC_M, AMO_M
);

//reset else transfer values
always_ff @(posedge clk) begin
    if (rst || clr) begin
        ALUResult_M <= '0;
        WriteData_M <= '0;
        PCPlus4_M   <= '0;
        Rd_M        <= '0;
        funct3_M    <= '0;
        RegWrite_M  <= '0;
        ResultSrc_M <= '0;
        MemWrite_M  <= '0;
        //extension A (atomic)
        funct5_M    <= '0;
        LR_M        <= '0;
        SC_M        <= '0;
        AMO_M       <= '0;
    end
    else if (en) begin
        ALUResult_M <= ALUResult_E;
        WriteData_M <= WriteData_E;
        PCPlus4_M   <= PCPlus4_E;
        Rd_M        <= Rd_E;
        funct3_M    <= funct3_E;
        RegWrite_M  <= RegWrite_E;
        ResultSrc_M <= ResultSrc_E;
        MemWrite_M  <= MemWrite_E;
        funct5_M    <= funct5_E;
        //extension A (atomic)
        LR_M        <= LR_E;
        SC_M        <= SC_E;
        AMO_M       <= AMO_E;
    end
end
endmodule
