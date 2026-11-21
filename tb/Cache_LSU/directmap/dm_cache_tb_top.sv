// cache + memory only, without lsu
module dm_cache_tb_top (
    input  logic        clk, rst,
    input  logic [31:0] addr,
    input  logic        rd_en, wr_en,
    input  logic [31:0] wr_data,
    input  logic [3:0]  byte_en,
    output logic [31:0] rd_data,
    output logic        stall
);
    logic mem_req, mem_wr, mem_ready;
    logic [31:0] mem_addr, mem_wdata, mem_rdata;
    logic [3:0] mem_byte_en;

    data_cache u_cache (
        .clk(clk), 
        .rst(rst), 
        .addr(addr), 
        .rd_en(rd_en), 
        .wr_en(wr_en),
        .wr_data(wr_data), 
        .byte_en(byte_en), 
        .rd_data(rd_data), 
        .stall(stall),
        .mem_ready(mem_ready), 
        .mem_rdata(mem_rdata), 
        .mem_req(mem_req),
        .mem_wr(mem_wr), 
        .mem_wdata(mem_wdata), 
        .mem_addr(mem_addr),
        .mem_byte_en(mem_byte_en)
    );

    main_memory u_mem (
        .clk(clk), 
        .rst(rst), 
        .mem_req(mem_req), 
        .mem_wr(mem_wr),
        .mem_wdata(mem_wdata), 
        .mem_byte_en(mem_byte_en), 
        .mem_addr(mem_addr),
        .mem_ready(mem_ready), 
        .mem_rdata(mem_rdata)
    );
endmodule
