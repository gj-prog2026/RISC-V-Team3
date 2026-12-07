module tw4_cache_top(
    input logic clk, rst, 
    input logic [31:0] ALUResult, WriteData,
    input logic [2:0] funct3,
    input logic MemRead, MemWrite,
    output logic [31:0] LoadData,
    output logic Stall,
    //to the arbiter's D port
    output logic        MemReq, MemWr,
    output logic [31:0] MemAddr, MemWData,
    output logic [3:0]  MemByteEn,
    input  logic        MemReady,
    input  logic [31:0] MemRData
);
    logic [31:0] Addr, StoreData, ReadData;
    logic [3:0] ByteEn;

tw4_lsu u_lsu (
    .ALUResult (ALUResult),
    .WriteData (WriteData),
    .funct3    (funct3),
    .ReadData  (ReadData),
    .Addr      (Addr),
    .StoreData (StoreData),
    .ByteEn    (ByteEn),
    .LoadData  (LoadData)
);

tw4_data_cache u_cache (
    .clk       (clk),
    .rst       (rst),
    .Addr      (Addr),
    .MemRead   (MemRead),
    .MemWrite  (MemWrite),
    .WriteData (StoreData),
    .ByteEn    (ByteEn),
    .ReadData  (ReadData),
    .Stall     (Stall),
    .MemReady  (MemReady),
    .MemRData  (MemRData),
    .MemReq    (MemReq),
    .MemWr     (MemWr),
    .MemWData  (MemWData),
    .MemAddr   (MemAddr),
    .MemByteEn (MemByteEn)
);

endmodule
