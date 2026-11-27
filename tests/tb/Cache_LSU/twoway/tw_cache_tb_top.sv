//Just for testing without the LSU 

// 2-way cache + memory only, no lsu
module tw_cache_tb_top (
    input  logic        clk, rst,
    input  logic [31:0] Addr,
    input  logic        MemRead, MemWrite,
    input  logic [31:0] WriteData,
    input  logic [3:0]  ByteEn,
    output logic [31:0] ReadData,
    output logic        Stall
);
    logic MemReq, MemWr, MemReady;
    logic [31:0] MemAddr, MemWData, MemRData;
    logic [3:0] MemByteEn;

    tw_data_cache u_cache (
        .clk(clk), .rst(rst), .Addr(Addr), .MemRead(MemRead), .MemWrite(MemWrite),
        .WriteData(WriteData), .ByteEn(ByteEn), .ReadData(ReadData), .Stall(Stall),
        .MemReady(MemReady), .MemRData(MemRData), .MemReq(MemReq),
        .MemWr(MemWr), .MemWData(MemWData), .MemAddr(MemAddr),
        .MemByteEn(MemByteEn)
    );

    // the 2-way main_memory has no rst port
    tw_main_memory u_mem (
        .clk(clk), .MemReq(MemReq), .MemWr(MemWr),
        .MemWData(MemWData), .MemByteEn(MemByteEn), .MemAddr(MemAddr),
        .MemReady(MemReady), .MemRData(MemRData)
    );
endmodule
