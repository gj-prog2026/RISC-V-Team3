//Data memory without a cache, used in top.sv when DATA_CACHE = 0
//same ports as tw4_cache_top so the two can be swapped
//128 KB, read is combinational, write on the rising edge, never stalls
module data_mem #(
    parameter ADDR_BITS = 17                //2^17 bytes = 128 KB, same as tw4_main_memory
)(
    input  logic        clk,
    input  logic        rst,                //unused, kept so the ports match tw4_cache_top
    input  logic [31:0] ALUResult,
    input  logic [31:0] WriteData,
    input  logic [2:0]  funct3,
    input  logic        MemRead,            //unused, a read has no side effects without a cache
    input  logic        MemWrite,
    output logic [31:0] LoadData,
    output logic        Stall
);
    logic [31:0] Addr, StoreData, ReadData;
    logic [3:0]  ByteEn;
    logic [31:0] ram [0:2**(ADDR_BITS-2)-1];

    //same LSU as the cache: ByteEn / StoreData for stores, align + extend for loads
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

    assign ReadData = ram[Addr[ADDR_BITS-1:2]];
    assign Stall = 1'b0;

     //data.hex: one byte per entry (the brief's format), placed at byte address 0x10000
    logic [7:0] data_bytes [0:2**ADDR_BITS-1];
    initial begin
        $readmemh("data.hex", data_bytes, 'h10000);
        for (int i = 0; i < 2**(ADDR_BITS-2); i++)
            ram[i] = {data_bytes[4*i+3], data_bytes[4*i+2], data_bytes[4*i+1], data_bytes[4*i]};
    end

    always_ff @(posedge clk)
        if (MemWrite) begin
            for (int i = 0; i < 4; i++) begin
                if (ByteEn[i]) ram[Addr[ADDR_BITS-1:2]][i*8 +: 8] <= StoreData[i*8 +: 8];
            end
        end

endmodule
