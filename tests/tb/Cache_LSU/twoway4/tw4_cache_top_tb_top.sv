// tw4_cache_top + tw4_main_memory for the stage 2 testbench
// tw4_cache_top now talks to the arbiter, so the testbench adds the memory here
module tw4_cache_top_tb_top (
    input  logic        clk, rst,
    input  logic [31:0] ALUResult, WriteData,
    input  logic [2:0]  funct3,
    input  logic        MemRead, MemWrite,
    output logic [31:0] LoadData,
    output logic        Stall
);
    logic        MemReq, MemWr, MemReady;
    logic [31:0] MemAddr, MemWData, MemRData;
    logic [3:0]  MemByteEn;
    logic [31:0] IData;   // fetch port not used here

    tw4_cache_top u_top (
        .clk(clk), .rst(rst), .ALUResult(ALUResult), .WriteData(WriteData),
        .funct3(funct3), .MemRead(MemRead), .MemWrite(MemWrite),
        .LoadData(LoadData), .Stall(Stall),
        .MemReq(MemReq), .MemWr(MemWr), .MemAddr(MemAddr), .MemWData(MemWData),
        .MemByteEn(MemByteEn), .MemReady(MemReady), .MemRData(MemRData)
    );

    tw4_main_memory u_mem (
        .clk(clk), .MemReq(MemReq), .MemWr(MemWr),
        .MemWData(MemWData), .MemByteEn(MemByteEn), .MemAddr(MemAddr),
        .MemReady(MemReady), .MemRData(MemRData),
        .IAddr(32'b0), .IData(IData)
    );
endmodule
