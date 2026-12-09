//line store for the i-cache: NLINES lines x 4 words, direct mapped, flip-flops
//index = Addr[IW+3:4], word = Addr[3:2], tag = Addr[31:IW+4]
//a line is invalidated when its fill starts and only made valid when the whole line is in
module icache_lines #(
    parameter NLINES = 16,                      //power of 2
    parameter IW     = $clog2(NLINES),          //index bits
    parameter TW     = 32 - 4 - IW              //tag bits
)(
    input  logic        clk,
    input  logic        clear,                  //invalidate every line
    //lookup
    input  logic [31:0] Addr,
    output logic        Hit,
    output logic [31:0] RData,
    //fill (FillAddr is the miss address, held for the whole fill)
    input  logic [31:0] FillAddr,
    input  logic        FillStart,              //clear the line's valid bit, write its tag
    input  logic        WEn,                    //write one word of the line
    input  logic [1:0]  WWord,
    input  logic [31:0] WData,
    input  logic        SetValid                //the whole line is in
);
    logic          valid [0:NLINES-1];
    logic [TW-1:0] tag   [0:NLINES-1];
    logic [31:0]   data  [0:NLINES-1][0:3];

    logic [IW-1:0] idx, fidx;
    assign idx  = Addr[IW+3:4];
    assign fidx = FillAddr[IW+3:4];

    assign Hit   = valid[idx] && (tag[idx] == Addr[31:IW+4]);
    assign RData = data[idx][Addr[3:2]];

    always_ff @(posedge clk) begin
        if (clear) begin
            for (int i = 0; i < NLINES; i++) valid[i] <= 1'b0;
        end else if (FillStart) begin
            valid[fidx] <= 1'b0;
            tag[fidx]   <= FillAddr[31:IW+4];
        end else if (SetValid) begin
            valid[fidx] <= 1'b1;
        end
        if (WEn) data[fidx][WWord] <= WData;
    end
endmodule
