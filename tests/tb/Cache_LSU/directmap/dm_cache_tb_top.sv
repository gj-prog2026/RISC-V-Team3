// cache + memory only, without lsu
module dm_cache_tb_top (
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

    data_cache u_cache (
        .clk(clk), 
        .rst(rst), 
        .Addr(Addr), 
        .MemRead(MemRead), 
        .MemWrite(MemWrite),
        .WriteData(WriteData), 
        .ByteEn(ByteEn), 
        .ReadData(ReadData), 
        .Stall(Stall),
        .MemReady(MemReady), 
        .MemRData(MemRData), 
        .MemReq(MemReq),
        .MemWr(MemWr), 
        .MemWData(MemWData), 
        .MemAddr(MemAddr),
        .MemByteEn(MemByteEn)
    );

    main_memory u_mem (
        .clk(clk), 
        .rst(rst), 
        .MemReq(MemReq), 
        .MemWr(MemWr),
        .MemWData(MemWData), 
        .MemByteEn(MemByteEn), 
        .MemAddr(MemAddr),
        .MemReady(MemReady), 
        .MemRData(MemRData)
    );
endmodule
