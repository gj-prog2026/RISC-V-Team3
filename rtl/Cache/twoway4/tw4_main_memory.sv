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
    logic [WIDTH-1:0] ram [0:8388607];    //32 MB, the part of the sdram Linux uses (sim only)

    //needed for quartus simulation to work
    // synthesis translate_off
    assign IData = ram[IAddr[24:2]];
    // synthesis translate_on

    //memory preload, simulation only (hidden from Quartus), one initial block so the order is fixed:
    //  1. data.hex (official IAC testbench), if the file exists: one byte per entry, at byte address 0x10000
    //  2. +flash=<file> (our scripts, built with +define+FLASH_PRELOAD): word $readmemh, overwrites 1
    // synthesis translate_off
    string      flash_file;
    logic [7:0] data_bytes [0:'h1FFFF];
    integer     data_fd;
    initial begin
        data_fd = $fopen("data.hex", "r");
        if (data_fd != 0) begin
            $fclose(data_fd);
            $readmemh("data.hex", data_bytes, 'h10000);
            for (int i = 'h4000; i < 'h8000; i++)
                ram[i] = {data_bytes[4*i+3], data_bytes[4*i+2], data_bytes[4*i+1], data_bytes[4*i]};
        end
`ifdef FLASH_PRELOAD
        if ($value$plusargs("flash=%s", flash_file)) $readmemh(flash_file, ram);
`endif
    end
    // synthesis translate_on

    // hold MemReq, MemAddr and MemWData steady until MemReady
    always_ff @(posedge clk) begin
        MemReady <= 1'b0;
        if (MemReq && !MemReady) begin
            if (MemWr) begin
                for (int i = 0; i < 4; i++)
                    if (MemByteEn[i])
                        ram[MemAddr[24:2]][i*8 +: 8] <= MemWData[i*8 +: 8];
            end else begin
                MemRData <= ram[MemAddr[24:2]];
            end
            MemReady <= 1'b1;
        end
    end
endmodule
