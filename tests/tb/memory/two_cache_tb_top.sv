//the real thing, minus the CPU: two tw4_data_cache copies share the SDRAM
//  u_dcache = D-cache (loads and stores)
//  u_icache = a read-only copy standing in for the I-cache (wr_en tied to 0)
//  walker port of the arbiter is unused here (PReq = 0)
module two_cache_tb_top (
    input  logic        clk, rst,
    //D side
    input  logic [31:0] d_addr, d_wr_data,
    input  logic        d_rd_en, d_wr_en,
    input  logic [3:0]  d_byte_en,
    output logic [31:0] d_rd_data,
    output logic        d_stall,
    //I side
    input  logic [31:0] i_addr,
    input  logic        i_rd_en,
    output logic [31:0] i_rd_data,
    output logic        i_stall,
    output logic        InitDone,
    output int          Errors,
    output int          Refreshes
);
    //cache <-> arbiter
    logic        DReq, DWr, DReady, IReq, IReady, IWr_unused, PReady, IRValid_unused;
    logic [31:0] DAddr, DWData, IAddr, IWData_unused, RData;
    logic [3:0]  DByteEn, IByteEn_unused;
    //arbiter <-> controller
    logic        MemReq, MemWr, MemReady, MemBurst, MemRValid;
    logic [31:0] MemAddr, MemWData, MemRData;
    logic [3:0]  MemByteEn;
    //controller <-> SDRAM
    logic        Cke, CsN, RasN, CasN, WeN, DqOe, ModeSet;
    logic [1:0]  Ba, Dqm;
    logic [12:0] A;
    logic [15:0] DqOut, DqIn;

    tw4_data_cache u_dcache (
        .clk(clk), .rst(rst), .addr(d_addr), .rd_en(d_rd_en), .wr_en(d_wr_en),
        .wr_data(d_wr_data), .byte_en(d_byte_en), .rd_data(d_rd_data), .stall(d_stall),
        .mem_ready(DReady), .mem_rdata(RData), .mem_req(DReq), .mem_wr(DWr),
        .mem_wdata(DWData), .mem_addr(DAddr), .mem_byte_en(DByteEn)
    );

    tw4_data_cache u_icache (
        .clk(clk), .rst(rst), .addr(i_addr), .rd_en(i_rd_en), .wr_en(1'b0),
        .wr_data(32'd0), .byte_en(4'hF), .rd_data(i_rd_data), .stall(i_stall),
        .mem_ready(IReady), .mem_rdata(RData), .mem_req(IReq), .mem_wr(IWr_unused),
        .mem_wdata(IWData_unused), .mem_addr(IAddr), .mem_byte_en(IByteEn_unused)
    );

    mem_arbiter u_arb (
        .clk(clk), .rst(rst),
        .DReq(DReq), .DWr(DWr), .DAddr(DAddr), .DWData(DWData), .DByteEn(DByteEn), .DReady(DReady),
        .IReq(IReq), .IAddr(IAddr), .IBurst(1'b0), .IRValid(IRValid_unused), .IReady(IReady),
        .PReq(1'b0), .PAddr(32'd0), .PReady(PReady),
        .RData(RData),
        .MemReq(MemReq), .MemWr(MemWr), .MemAddr(MemAddr), .MemWData(MemWData),
        .MemByteEn(MemByteEn), .MemReady(MemReady), .MemRData(MemRData),
        .MemBurst(MemBurst), .MemRValid(MemRValid)
    );

    sdram_ctrl  #(.INIT_CYCLES(5010)) u_ctrl (.*);
    //the chip clock is the controller clock inverted, like DRAM_CLK on the board
    sdram_model #(.CLK_NS(20)) u_sdram (.*, .clk(!clk));
endmodule
