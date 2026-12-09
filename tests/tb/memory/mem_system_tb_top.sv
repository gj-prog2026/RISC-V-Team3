//mem_arbiter + sdram_ctrl + SDRAM model
//the C++ testbench plays the three masters (D-cache, I-cache, page-table walker)
module mem_system_tb_top (
    input  logic        clk, rst,
    input  logic        DReq, DWr,
    input  logic [31:0] DAddr, DWData,
    input  logic [3:0]  DByteEn,
    output logic        DReady,
    input  logic        IReq,
    input  logic [31:0] IAddr,
    input  logic        IBurst,
    output logic        IRValid,
    output logic        IReady,
    input  logic        PReq,
    input  logic [31:0] PAddr,
    output logic        PReady,
    output logic [31:0] RData,
    output logic        InitDone,
    output int          Errors,
    output int          Refreshes
);
    logic        MemReq, MemWr, MemReady;
    logic [31:0] MemAddr, MemWData, MemRData;
    logic [3:0]  MemByteEn;
    logic        Cke, CsN, RasN, CasN, WeN, DqOe, ModeSet;
    logic [1:0]  Ba, Dqm;
    logic [12:0] A;
    logic [15:0] DqOut, DqIn;
    logic MemBurst, MemRValid;

    mem_arbiter u_arb   (.*);
    sdram_ctrl  #(.INIT_CYCLES(5010)) u_ctrl (.*);
    //the chip clock is the controller clock inverted, like DRAM_CLK on the board
    sdram_model #(.CLK_NS(20)) u_sdram (.*, .clk(!clk));
endmodule
