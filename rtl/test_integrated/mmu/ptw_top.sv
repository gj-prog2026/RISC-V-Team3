module ptw_top (
    input  logic        clk,
    input  logic        rst,

    input  logic        req_valid_i,    // 1: when TLB misses and wants a walk
    input  logic [19:0] req_vpn_i,      // requested virtual page number
    input  logic        req_is_inst_i,  // miss comes from ITLB (instr fetch)
    input  logic        req_is_store_i, // a store, AMO / SC

    input  logic        flush_i,
    input  logic [21:0] satp_ppn_i,

    output logic        mem_req_o,
    output logic [33:0] mem_addr_o,
    input  logic        mem_ready_i,
    input  logic        mem_rvalid_i,
    input  logic [31:0] mem_rdata_i,
    input  logic        mem_err_i,

    output logic        busy_o,

    output logic        refill_o,
    output logic        refill_is_inst_o,
    output logic [19:0] refill_vpn_o,
    output logic [21:0] refill_ppn_o,
    output logic        refill_mega_o,
    output logic [7:0]  refill_perm_o,

    output logic        page_fault_o,
    output logic        access_fault_o,
    output logic        fault_is_inst_o,
    output logic        fault_is_store_o
);

logic        start, pte_load, descend;
logic        level;
logic [19:0] vpn;
logic        is_inst, is_store;
logic [31:0] pte;
logic        is_ptr, is_leaf, pte_fault, is_mega;
logic [21:0] ppn;

ptw_fsm u_fsm (
    .clk            (clk),
    .rst            (rst),
    .req_valid_i    (req_valid_i),
    .flush_i        (flush_i),
    .is_ptr_i       (is_ptr),
    .is_leaf_i      (is_leaf),
    .fault_i        (pte_fault),
    .mem_ready_i    (mem_ready_i),
    .mem_rvalid_i   (mem_rvalid_i),
    .mem_err_i      (mem_err_i),
    .mem_req_o      (mem_req_o),
    .start_o        (start),
    .pte_load_o     (pte_load),
    .descend_o      (descend),
    .busy_o         (busy_o),
    .refill_o       (refill_o),
    .page_fault_o   (page_fault_o),
    .access_fault_o (access_fault_o)
);

ptw_regs u_regs (
    .clk        (clk),
    .rst        (rst),
    .start_i    (start),
    .pte_load_i (pte_load),
    .descend_i  (descend),
    .vpn_i      (req_vpn_i),
    .is_inst_i  (req_is_inst_i),
    .is_store_i (req_is_store_i),
    .rdata_i    (mem_rdata_i),
    .vpn_o      (vpn),
    .is_inst_o  (is_inst),
    .is_store_o (is_store),
    .level_o    (level),
    .pte_o      (pte)
);

ptw_addr u_addr (
    .level_i    (level),
    .satp_ppn_i (satp_ppn_i),
    .pte_ppn_i  (pte[31:10]),
    .vpn_i      (vpn),
    .pte_addr_o (mem_addr_o)
);

pte_decode u_decode (
    .pte_i     (pte),
    .level_i   (level),
    .fault_o   (pte_fault),
    .is_ptr_o  (is_ptr),
    .is_leaf_o (is_leaf),
    .mega_o    (is_mega),
    .ppn_o     (ppn)
);

// is_inst selects TLB: 1: ITLB (fetch missed); 0: DTLB (store/load miss)
// refill_ signals indicate the fields to fill TLB
assign refill_is_inst_o = is_inst;
assign refill_vpn_o     = vpn;
assign refill_ppn_o     = ppn;
assign refill_mega_o    = is_mega;
assign refill_perm_o    = pte[7:0];

assign fault_is_inst_o  = is_inst;
assign fault_is_store_o = is_store;

endmodule
