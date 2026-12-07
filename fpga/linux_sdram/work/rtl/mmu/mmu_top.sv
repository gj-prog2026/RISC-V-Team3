module mmu_top #(
    // specify the parameters (slots for each TLB)
    // so that only have to modify from top in case of changes
    parameter ITLB_ENTRIES = 16,
    parameter DTLB_ENTRIES = 16
)(
    input  logic        clk,
    input  logic        rst,

    input  logic        satp_mode_i,
    input  logic [21:0] satp_ppn_i,
    input  logic [1:0]  priv_i,
    input  logic        mprv_i,
    input  logic [1:0]  mpp_i,
    input  logic        sum_i,
    input  logic        mxr_i,

    input  logic        sfence_i,
    input  logic        kill_i,

    input  logic        if_req_i,
    input  logic [31:0] if_va_i,
    output logic [33:0] if_pa_o,
    output logic        if_fault_o,
    output logic [4:0]  if_cause_o,
    output logic [31:0] if_tval_o,
    output logic        if_stall_o,

    input  logic        mem_req_i,
    input  logic [31:0] mem_va_i,
    input  logic        mem_is_store_i,
    output logic [33:0] mem_pa_o,
    output logic        mem_fault_o,
    output logic [4:0]  mem_cause_o,
    output logic [31:0] mem_tval_o,
    output logic        mem_stall_o,

    output logic        ptw_mem_req_o,
    output logic [33:0] ptw_mem_addr_o,
    input  logic        ptw_mem_ready_i,
    input  logic        ptw_mem_rvalid_i,
    input  logic [31:0] ptw_mem_rdata_i,
    input  logic        ptw_mem_err_i
);

logic       if_en, mem_en;
logic [1:0] data_priv;

mmu_translate_en u_xlate (
    .satp_mode_i (satp_mode_i),
    .priv_lev_i  (priv_i),
    .mprv_i      (mprv_i),
    .mpp_i       (mpp_i),
    .if_en_o     (if_en),
    .mem_en_o    (mem_en),
    .data_priv_o (data_priv)
);

logic        itlb_hit,  dtlb_hit;
logic [21:0] itlb_ppn,  dtlb_ppn;
logic        itlb_mega, dtlb_mega;
logic [7:0]  itlb_perm, dtlb_perm;

logic        refill, refill_is_inst, refill_mega;
logic [19:0] refill_vpn;
logic [21:0] refill_ppn;
logic [7:0]  refill_perm;

mmu_tlb #(.ENTRIES(ITLB_ENTRIES)) u_itlb (
    .clk           (clk),
    .rst           (rst),
    .flush_i       (sfence_i),
    .lookup_vpn_i  (if_va_i[31:12]),
    .hit_o         (itlb_hit),
    .ppn_o         (itlb_ppn),
    .mega_o        (itlb_mega),
    .perm_o        (itlb_perm),
    .refill_i      (refill & refill_is_inst),
    .refill_vpn_i  (refill_vpn),
    .refill_ppn_i  (refill_ppn),
    .refill_mega_i (refill_mega),
    .refill_perm_i (refill_perm)
);

mmu_tlb #(.ENTRIES(DTLB_ENTRIES)) u_dtlb (
    .clk           (clk),
    .rst           (rst),
    .flush_i       (sfence_i),
    .lookup_vpn_i  (mem_va_i[31:12]),
    .hit_o         (dtlb_hit),
    .ppn_o         (dtlb_ppn),
    .mega_o        (dtlb_mega),
    .perm_o        (dtlb_perm),
    .refill_i      (refill & ~refill_is_inst),
    .refill_vpn_i  (refill_vpn),
    .refill_ppn_i  (refill_ppn),
    .refill_mega_i (refill_mega),
    .refill_perm_i (refill_perm)
);

logic i_xlate, d_xlate;
logic i_hit,   d_hit;
logic i_miss,  d_miss;

assign i_xlate = if_req_i  & if_en;
assign d_xlate = mem_req_i & mem_en;
assign i_hit   = i_xlate &  itlb_hit;
assign d_hit   = d_xlate &  dtlb_hit;
assign i_miss  = i_xlate & ~itlb_hit;
assign d_miss  = d_xlate & ~dtlb_hit;

logic        ptw_busy;
logic        req_valid, req_is_inst, req_is_store;
logic [19:0] req_vpn;
logic        walk_pf, walk_af, walk_is_inst, walk_is_store;

mmu_walk_arb u_arb (
    .walker_busy_i  (ptw_busy),
    .i_miss_i       (i_miss),
    .i_vpn_i        (if_va_i[31:12]),
    .d_miss_i       (d_miss),
    .d_vpn_i        (mem_va_i[31:12]),
    .d_is_store_i   (mem_is_store_i),
    .req_valid_o    (req_valid),
    .req_vpn_o      (req_vpn),
    .req_is_inst_o  (req_is_inst),
    .req_is_store_o (req_is_store)
);

ptw_top u_ptw (
    .clk              (clk),
    .rst              (rst),
    .req_valid_i      (req_valid),
    .req_vpn_i        (req_vpn),
    .req_is_inst_i    (req_is_inst),
    .req_is_store_i   (req_is_store),
    .flush_i          (sfence_i | kill_i),
    .satp_ppn_i       (satp_ppn_i),
    .mem_req_o        (ptw_mem_req_o),
    .mem_addr_o       (ptw_mem_addr_o),
    .mem_ready_i      (ptw_mem_ready_i),
    .mem_rvalid_i     (ptw_mem_rvalid_i),
    .mem_rdata_i      (ptw_mem_rdata_i),
    .mem_err_i        (ptw_mem_err_i),
    .busy_o           (ptw_busy),
    .refill_o         (refill),
    .refill_is_inst_o (refill_is_inst),
    .refill_vpn_o     (refill_vpn),
    .refill_ppn_o     (refill_ppn),
    .refill_mega_o    (refill_mega),
    .refill_perm_o    (refill_perm),
    .page_fault_o     (walk_pf),
    .access_fault_o   (walk_af),
    .fault_is_inst_o  (walk_is_inst),
    .fault_is_store_o (walk_is_store)
);

logic i_perm_fault, d_perm_fault;

mmu_perm_check u_iperm (
    .check_en_i (i_hit),
    .perm_i     (itlb_perm),
    .priv_i     (priv_i),
    .is_inst_i  (1'b1),
    .is_store_i (1'b0),
    .sum_i      (sum_i),
    .mxr_i      (mxr_i),
    .fault_o    (i_perm_fault)
);

mmu_perm_check u_dperm (
    .check_en_i (d_hit),
    .perm_i     (dtlb_perm),
    .priv_i     (data_priv),
    .is_inst_i  (1'b0),
    .is_store_i (mem_is_store_i),
    .sum_i      (sum_i),
    .mxr_i      (mxr_i),
    .fault_o    (d_perm_fault)
);

logic i_pa_fault_raw, d_pa_fault_raw;

mmu_pa_form u_ipa (
    .en_i       (if_en),
    .va_i       (if_va_i),
    .ppn_i      (itlb_ppn),
    .mega_i     (itlb_mega),
    .pa_o       (if_pa_o),
    .pa_fault_o (i_pa_fault_raw)
);

mmu_pa_form u_dpa (
    .en_i       (mem_en),
    .va_i       (mem_va_i),
    .ppn_i      (dtlb_ppn),
    .mega_i     (dtlb_mega),
    .pa_o       (mem_pa_o),
    .pa_fault_o (d_pa_fault_raw)
);

mmu_fault u_fault (
    .i_miss_i       (i_miss),
    .i_perm_fault_i (i_perm_fault),
    .i_pa_fault_i   (i_pa_fault_raw & i_hit),
    .if_va_i        (if_va_i),
    .d_miss_i       (d_miss),
    .d_perm_fault_i (d_perm_fault),
    .d_pa_fault_i   (d_pa_fault_raw & d_hit),
    .d_is_store_i   (mem_is_store_i),
    .mem_va_i       (mem_va_i),
    .walk_pf_i      (walk_pf),
    .walk_af_i      (walk_af),
    .walk_is_inst_i (walk_is_inst),
    .if_fault_o     (if_fault_o),
    .if_cause_o     (if_cause_o),
    .if_tval_o      (if_tval_o),
    .if_stall_o     (if_stall_o),
    .mem_fault_o    (mem_fault_o),
    .mem_cause_o    (mem_cause_o),
    .mem_tval_o     (mem_tval_o),
    .mem_stall_o    (mem_stall_o)
);

endmodule
