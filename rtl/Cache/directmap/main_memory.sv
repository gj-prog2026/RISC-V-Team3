module main_memory #(
    parameter WIDTH = 32
)(
    input  logic             clk,
    input logic              rst,
    input  logic             MemReq,
    input  logic             MemWr,
    input  logic [WIDTH-1:0] MemWData,
    input  logic [3:0]       MemByteEn,
    input  logic [WIDTH-1:0] MemAddr,
    output logic             MemReady,
    output logic [WIDTH-1:0] MemRData
);
    logic [WIDTH-1:0] ram [0:32767];

    // hold MemReq, MemAddr and MemWData steady until MemReady
    always_ff @(posedge clk) begin
        if (rst) begin
            MemReady <= 1'b0;
        end else begin
            MemReady <= 1'b0;
            if (MemReq && !MemReady) begin
                if (MemWr) begin
                    for (int i = 0; i < 4; i++)
                        if (MemByteEn[i])
                            ram[MemAddr[16:2]][i*8 +: 8] <= MemWData[i*8 +: 8];
                end else begin
                    MemRData <= ram[MemAddr[16:2]];
                end
                MemReady <= 1'b1;   // for both reads and writes
            end
        end
    end
endmodule
