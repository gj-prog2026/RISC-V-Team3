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
    output logic        Stall,
    
    //adds second read-only port on RAM for CPU to fetch instructions from RAM
    input  logic [31:0] IAddr,      //fetch address for code in ram
    output logic [31:0] IData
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
    assign IData = ram[IAddr[ADDR_BITS-1:2]];

    //loads flash image in top 64kB RAM
    string flash_file;
    initial if ($value$plusargs("flash=%s", flash_file)) $readmemh(flash_file, ram);

     //+flash=<file> preloads RAM with $readmemh (used for pdf.s data at 0x10000)
    string flash_file;
    initial if ($value$plusargs("flash=%s", flash_file)) $readmemh(flash_file, ram);

    always_ff @(posedge clk)
        if (MemWrite) begin
            for (int i = 0; i < 4; i++) begin
                if (ByteEn[i]) ram[Addr[ADDR_BITS-1:2]][i*8 +: 8] <= StoreData[i*8 +: 8];
            end
        end

endmodule
