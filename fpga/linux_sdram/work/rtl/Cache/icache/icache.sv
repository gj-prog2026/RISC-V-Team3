//i-cache using the direct mapped data_cache, read only
module icache (
    input  logic        clk,
    input  logic        rst,
    input  logic [31:0] PC,
    //to the arbiter's I port
    output logic        MemReq,
    output logic [31:0] MemAddr,
    input  logic        MemReady,
    input  logic [31:0] MemRData,
    output logic [31:0] Instr,
    output logic        Miss,
    input  logic        Flush,
    output logic        FlushDone
);
    logic cacheable;
    assign cacheable = (PC[31:12] != 20'hBFC00);   //boot rom not cached

    //hold the miss address, pc can move during a fill
    logic        busy;
    logic [31:0] miss_pc, CAddr;
    logic        CStall;
    assign CAddr = busy ? miss_pc : PC;

    always_ff @(posedge clk) begin
        if (rst)                  busy <= 1'b0;
        else if (MemReady)        busy <= 1'b0;
        else if (MemReq && !busy) begin
            busy    <= 1'b1;
            miss_pc <= PC;
        end
    end

    data_cache ic (
        .clk       (clk),
        .rst       (rst || (Flush && !MemReq)),     // this means reset cannot happen if there is a request being processed to prevent deadlock
        .Addr      (CAddr),
        .MemRead   (cacheable && !Flush),
        .MemWrite  (1'b0),
        .WriteData ('0),
        .ByteEn    ('0),
        .ReadData  (Instr),
        .Stall     (CStall),
        .MemReady  (MemReady),
        .MemRData  (MemRData),
        .MemAddr   (MemAddr),
        .MemReq    (MemReq),
        .MemWr     (),
        .MemWData  (),
        .MemByteEn ()
    );

    assign Miss = CStall || (busy && (PC != miss_pc)); 

    logic flushed;
    always_ff @(posedge clk) begin
        if (rst || !Flush) flushed <= 1'b0;
        else               flushed <= 1'b1;
    end
    assign FlushDone = Flush && flushed && !busy;   //wait for fill before fence.i
endmodule
