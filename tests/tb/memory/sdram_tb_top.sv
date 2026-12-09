//sdram_ctrl + SDRAM model, the C++ testbench plays the CPU side
//CLK_NS picks the clock (20 = 50 MHz, 10 = 100 MHz), the controller cycle counts follow
module sdram_tb_top #(
    parameter int CLK_NS      = 20,
    parameter int INIT_CYCLES = 100000 / CLK_NS + 10,
    parameter int REF_CYCLES  = (7800 - 16 * CLK_NS) / CLK_NS,   // 7.8 us limit minus a burst (~16 cycles) of delay
    parameter int CL          = 2,
    parameter int T_RP        = (15 + CLK_NS - 1) / CLK_NS,
    parameter int T_RCD       = (15 + CLK_NS - 1) / CLK_NS,
    parameter int T_RC        = (63 + CLK_NS - 1) / CLK_NS
)(
    input  logic        clk, rst,
    input  logic        MemReq, MemWr,
    input  logic [31:0] MemAddr, MemWData,
    input  logic [3:0]  MemByteEn,
    input  logic        MemBurst,
    output logic        MemRValid,
    output logic        MemReady,
    output logic [31:0] MemRData,
    output logic        InitDone,
    output int          Errors,
    output int          Refreshes
);
    logic        Cke, CsN, RasN, CasN, WeN, DqOe, ModeSet;
    logic [1:0]  Ba, Dqm;
    logic [12:0] A;
    logic [15:0] DqOut, DqIn;

    sdram_ctrl #(
        .INIT_CYCLES(INIT_CYCLES), .REF_CYCLES(REF_CYCLES), .CL(CL),
        .T_RP(T_RP), .T_RCD(T_RCD), .T_RC(T_RC)
    ) u_ctrl (.*);

    //the chip clock is the controller clock inverted, like DRAM_CLK on the board
    sdram_model #(.CLK_NS(CLK_NS)) u_sdram (.*, .clk(!clk));
endmodule
