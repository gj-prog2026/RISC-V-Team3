// this module decides whether to translate the address through TLB
// or take the address as physical addr directly (happens in M mode only)
// translation happens when Linux turns paging on (satp_mode_i = 1) and in S/U mode
module mmu_translate_en(
    input  logic       satp_mode_i,     // controlled by Linux: 0: no translation; 1: translation allowed (Sv32)
    input  logic [1:0] priv_lev_i,      // decides whether to translate the addr (since M mode doesn't use MMU)
    input  logic       mprv_i,  // modify priviledge (mstatus[17])
    input  logic [1:0] mpp_i,   // machine previous privilege (mstatus[12:11])

    output logic       if_en_o,     // enable instr fetch translation
    output logic       mem_en_o,    // enable memory load/store translation
    output logic [1:0] data_priv_o
);
    localparam logic [1:0] PRIV_U = 2'b00;
    localparam logic [1:0] PRIV_S = 2'b01;
    localparam logic [1:0] PRIV_M = 2'b11;

    assign data_priv_o = mprv_i ? mpp_i : priv_lev_i;
    assign if_en_o  = satp_mode_i & ((priv_lev_i == PRIV_U) | (priv_lev_i == PRIV_S));
    assign mem_en_o = satp_mode_i & ((data_priv_o == PRIV_U) | (data_priv_o == PRIV_S));
endmodule
