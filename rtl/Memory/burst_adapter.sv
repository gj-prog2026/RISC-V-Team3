//burst_adapter: lets a burst master (the i-cache, or the arbiter's memory port) use a
//memory that only does single words (tw4_main_memory in simulation, data_mem's fetch port)
//
//master side: the burst contract (same as sdram_ctrl's CPU side)
//  MBurst = 0 -> passed straight through, one word, MRValid with MReady for a read
//  MBurst = 1 -> MAddr is line aligned; LINE_WORDS single reads at +0, +4, ...;
//                MRValid with every word, MReady only with the last one
//memory side: single-word handshake (SReq held until SReady, SReady a one-cycle pulse,
//  a new request is taken when SReq && !SReady), so holding SReq high and moving SAddr
//  on after each SReady gives one word every 2 cycles
//simulation paths only: the board's sdram_ctrl does real bursts and doesn't use this
module burst_adapter #(
    parameter int LINE_WORDS = 4
)(
    input  logic        clk,
    input  logic        rst,
    //master side
    input  logic        MReq,
    input  logic        MWr,
    input  logic        MBurst,
    input  logic [31:0] MAddr,
    input  logic [31:0] MWData,
    input  logic [3:0]  MByteEn,
    output logic        MReady,
    output logic        MRValid,
    output logic [31:0] MRData,
    //memory side
    output logic        SReq,
    output logic        SWr,
    output logic [31:0] SAddr,
    output logic [31:0] SWData,
    output logic [3:0]  SByteEn,
    input  logic        SReady,
    input  logic [31:0] SRData
);
    localparam int WBITS = $clog2(LINE_WORDS);
    localparam logic [WBITS-1:0] LAST_W = WBITS'(LINE_WORDS - 1);

    logic [WBITS-1:0] idx;          //which word of the line is being read
    logic             last;         //this word finishes the access

    assign last = !MBurst || (idx == LAST_W);

    //request side: everything passes through, only the address steps through the line
    assign SReq    = MReq;
    assign SWr     = MWr;
    assign SWData  = MWData;
    assign SByteEn = MByteEn;
    assign SAddr   = MBurst ? {MAddr[31:WBITS+2], idx, 2'b00} : MAddr;

    //response side: every returned read word is an MRValid, only the last one is MReady
    assign MRData  = SRData;
    assign MRValid = SReady && !MWr;
    assign MReady  = SReady && last;

    always_ff @(posedge clk) begin
        if (rst)                   idx <= '0;
        else if (SReady && MBurst) idx <= last ? '0 : idx + 1'b1;
    end
endmodule
