//i-cache, read only, direct mapped, 4-word (16-byte) lines
//each miss asks for the whole line as one burst (MemBurst = 1) and stores the words as
//they arrive (MemRValid); the line becomes valid only when the last word is in (MemReady)
module icache #(
    parameter NLINES = 16                       //number of lines (16 x 16 bytes = 256 bytes)
)(
    input  logic        clk,
    input  logic        rst,
    input  logic [31:0] PC,
    //to the arbiter's I port
    output logic        MemReq,                 //held high until MemReady
    output logic [31:0] MemAddr,                //line address, 16-byte aligned, held until MemReady
    output logic        MemBurst,               //1 = 4-word line read (always, for the i-cache)
    input  logic        MemRValid,              //one pulse per word, words in address order
    input  logic        MemReady,               //with the 4th MemRValid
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
    logic [31:0] miss_pc;
    logic [1:0]  beat;                          //which word of the line comes next

    //fence.i resets the cache, but only when no request is in flight: dropping MemReq in the
    //middle of a fill leaves the arbiter locked to the i-cache waiting for MemReady (deadlock)
    logic crst;
    assign crst = rst || (Flush && !MemReq);

    logic        hit;
    logic [31:0] line_word;
    logic        start;
    assign start = !busy && cacheable && !Flush && !hit;

    always_ff @(posedge clk) begin
        if (crst)                 busy <= 1'b0;
        else if (MemReady)        busy <= 1'b0;
        else if (start) begin
            busy    <= 1'b1;
            miss_pc <= PC;
        end
    end

    always_ff @(posedge clk) begin
        if (crst || start)   beat <= 2'd0;
        else if (MemRValid)  beat <= beat + 2'd1;
    end

    icache_lines #(.NLINES(NLINES)) lines (
        .clk       (clk),
        .clear     (crst),
        .Addr      (PC),
        .Hit       (hit),
        .RData     (line_word),
        .FillAddr  (busy ? miss_pc : PC),
        .FillStart (start),
        .WEn       (busy && MemRValid),
        .WWord     (beat),
        .WData     (MemRData),
        .SetValid  (busy && MemReady && !Flush)     //a fence.i during the fill: leave the line invalid
    );

    assign MemReq   = busy;
    assign MemAddr  = {miss_pc[31:4], 4'b0};
    assign MemBurst = MemReq;

    //deliver when the fill finishes: the last word comes straight from MemRData,
    //the others are already in the line
    logic last_word;
    assign last_word = busy && MemReady && (PC == miss_pc) && (miss_pc[3:2] == 2'd3);
    assign Instr = last_word ? MemRData : line_word;

    always_comb begin
        if (busy)       Miss = !(MemReady && PC == miss_pc);  //no hit on a half-filled line
        else            Miss = cacheable && !Flush && !hit;
    end

    logic flushed;
    always_ff @(posedge clk) begin
        if (rst || !Flush) flushed <= 1'b0;
        else               flushed <= 1'b1;
    end
    assign FlushDone = Flush && flushed && !busy;   //wait for fill before fence.i
endmodule
