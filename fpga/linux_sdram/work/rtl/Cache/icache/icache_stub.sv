//stand-in for an i-cache (none built yet), same ports so a real one can be swapped in
//instructions pass straight through from ram (no caching)
//flush handshake: Flush stays high while fence.i waits in execute,
//FlushDone goes high once every line is invalid, fence.i then moves on
//FLUSH_CYCLES fakes how long the invalidate takes (0 = same cycle)
module icache_stub #(
    parameter FLUSH_CYCLES = 2
)(
    input  logic        clk,
    input  logic        rst,
    input  logic [31:0] PC,         //fetch address
    input  logic [31:0] MemInstr,   //word at PC from ram
    output logic [31:0] Instr,      //to ifu
    input  logic        Flush,      //from fence.i in execute
    output logic        FlushDone   //lines invalid, fence.i can leave
);
    logic [3:0] cnt;

    assign Instr = MemInstr;

    //counts while Flush is high, resets when fence.i leaves
    always_ff @(posedge clk) begin
        if (rst || !Flush) cnt <= '0;
        else if (!FlushDone) cnt <= cnt + 1;
    end

    assign FlushDone = Flush && (cnt == FLUSH_CYCLES[3:0]);

    logic unused;
    assign unused = ^PC;    //real cache uses PC for tag/index
endmodule
