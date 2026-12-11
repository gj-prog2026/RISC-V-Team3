module tw4_main_memory #(
    parameter WIDTH = 32
)(
    input  logic             clk,
    input  logic             MemReq,
    input  logic             MemWr,
    input  logic [WIDTH-1:0] MemWData,
    input  logic [3:0]       MemByteEn,
    input  logic [WIDTH-1:0] MemAddr,
    output logic             MemReady,
    output logic [WIDTH-1:0] MemRData
);
    logic [WIDTH-1:0] ram [0:32767];

    //data.hex: one byte per entry (the brief's format), placed at byte address 0x10000
    logic [7:0] data_bytes [0:2**17-1];
    initial begin
        $readmemh("data.hex", data_bytes, 'h10000);
        for (int i = 0; i < 2**15; i++)
            ram[i] = {data_bytes[4*i+3], data_bytes[4*i+2], data_bytes[4*i+1], data_bytes[4*i]};
    end

    // hold MemReq, MemAddr and MemWData steady until MemReady
    always_ff @(posedge clk) begin
        MemReady <= 1'b0;
        if (MemReq && !MemReady) begin
            if (MemWr) begin
                for (int i = 0; i < 4; i++)
                    if (MemByteEn[i])
                        ram[MemAddr[16:2]][i*8 +: 8] <= MemWData[i*8 +: 8];
            end else begin
                MemRData <= ram[MemAddr[16:2]];
            end
            MemReady <= 1'b1;
        end
    end
endmodule
