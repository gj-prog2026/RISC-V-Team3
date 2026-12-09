//cpu + sdram_ctrl + sdram model, so top_tb.cpp can run the programs on the sdram
module top_sdram (
    input  logic        clk,
    input  logic        rst,
    input  logic        trigger,
    output logic [31:0] a0,
    output int          Errors      //sdram timing errors from the model
);
    logic        cke, cs_n, ras_n, cas_n, we_n, dq_oe;
    logic [1:0]  ba, dqm;
    logic [12:0] addr;
    logic [15:0] dq_out, dq_in;

    top #(.DATA_CACHE(1), .USE_SDRAM(1)) cpu (
        .clk(clk), .rst(rst), .trigger(trigger), .a0(a0),
        .uart0_tx(), .uart0_rx(1'b1), .uart1_tx(), .uart1_rx(1'b1),
        .DRAM_CKE(cke), .DRAM_CS_N(cs_n), .DRAM_RAS_N(ras_n), .DRAM_CAS_N(cas_n), .DRAM_WE_N(we_n),
        .DRAM_BA(ba), .DRAM_ADDR(addr), .DRAM_DQM(dqm),
        .DRAM_DQ_OUT(dq_out), .DRAM_DQ_OE(dq_oe), .DRAM_DQ_IN(dq_in)
    );

    //the chip clock is the cpu clock inverted, like DRAM_CLK on the board (fpga/de10_top.sv)
    sdram_model ram (
        .clk(!clk), .Cke(cke), .CsN(cs_n), .RasN(ras_n), .CasN(cas_n), .WeN(we_n),
        .Ba(ba), .A(addr), .Dqm(dqm), .DqOut(dq_out), .DqOe(dq_oe), .DqIn(dq_in),
        .Errors(Errors), .Refreshes(), .ModeSet()
    );
endmodule
