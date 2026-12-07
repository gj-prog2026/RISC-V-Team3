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
    output logic [WIDTH-1:0] MemRData,
    input  logic [WIDTH-1:0] IAddr,     //fetch port, read only
    output logic [WIDTH-1:0] IData
);
    logic [WIDTH-1:0] ram [0:(1<<25)-1];   //sim: 128 MB    //32 MB, the part of the sdram Linux uses (sim only)

    //needed for quartus simulation to work
    // synthesis translate_off
    assign IData = ram[IAddr[26:2]];
    // synthesis translate_on

    //+flash=<file> preloads the flash window for the boot rom
    // synthesis translate_off
    string flash_file;
    initial if ($value$plusargs("flash=%s", flash_file)) $readmemh(flash_file, ram);
    // synthesis translate_on

    // hold MemReq, MemAddr and MemWData steady until MemReady
    always_ff @(posedge clk) begin
        MemReady <= 1'b0;
        if (MemReq && !MemReady) begin
            if (MemWr) begin
                for (int i = 0; i < 4; i++)
                    if (MemByteEn[i])
                        ram[MemAddr[26:2]][i*8 +: 8] <= MemWData[i*8 +: 8];
            end else begin
                MemRData <= ram[MemAddr[26:2]];
            end
            MemReady <= 1'b1;
        end
    end
endmodule
