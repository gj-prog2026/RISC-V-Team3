//i-cache using the direct mapped data_cache, read only
module icache (
    input  logic        clk,
    input  logic        rst,
    input  logic [31:0] PC,
    input  logic [31:0] MemInstr,
    output logic [31:0] Instr,
    output logic        Miss,
    input  logic        Flush,
    output logic        FlushDone
);
    logic cacheable, MemReq;
    assign cacheable = (PC[31:12] != 20'hBFC00);   //boot rom not cached

    data_cache ic (
        .clk       (clk),
        .rst       (rst || Flush),
        .Addr      (PC),
        .MemRead   (cacheable && !Flush),
        .MemWrite  (1'b0),
        .WriteData ('0),
        .ByteEn    ('0),
        .ReadData  (Instr),
        .Stall     (Miss),
        .MemReady  (MemReq),
        .MemRData  (MemInstr),
        .MemReq    (MemReq),
        .MemWr     (),
        .MemWData  (),
        .MemAddr   (),
        .MemByteEn ()
    );

    logic flushed;
    always_ff @(posedge clk) begin
        if (rst || !Flush) flushed <= 1'b0;
        else               flushed <= 1'b1;
    end
    assign FlushDone = Flush && flushed;
endmodule
