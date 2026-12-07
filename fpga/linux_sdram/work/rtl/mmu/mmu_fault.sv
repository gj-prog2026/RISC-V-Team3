// this module handles all the faults from MMU
// and output labelled fault to Linux for interpretation (e.g. cause of fault)
// which Linux will read and decide what to do
// this module also tells the pipeline when to wait
module mmu_fault(
    input  logic        i_miss_i,
    input  logic        i_perm_fault_i,
    input  logic        i_pa_fault_i,   // PA form of ITLB but translated PA != 32 bits
    input  logic [31:0] if_va_i,    // virtual PC being fetched

    input  logic        d_miss_i,
    input  logic        d_perm_fault_i,
    input  logic        d_pa_fault_i,
    input  logic        d_is_store_i,
    input  logic [31:0] mem_va_i,

    input  logic        walk_pf_i,
    input  logic        walk_af_i,
    input  logic        walk_is_inst_i,

//----- to the trap logic (F stage) --------//
    output logic        if_fault_o,
    output logic [4:0]  if_cause_o,
    output logic [31:0] if_tval_o,
    output logic        if_stall_o,

//----- to the trap logic (M stage) --------//
    output logic        mem_fault_o,
    output logic [4:0]  mem_cause_o,
    output logic [31:0] mem_tval_o,
    output logic        mem_stall_o
);

// page fault/ fetch access fault
logic i_pf, i_af;   // instr side
logic d_pf, d_af;   // data side

assign i_pf = i_perm_fault_i | (walk_pf_i &  walk_is_inst_i);
assign i_af = i_pa_fault_i | (walk_af_i &  walk_is_inst_i);

assign d_pf = d_perm_fault_i | (walk_pf_i & ~walk_is_inst_i);
assign d_af = d_pa_fault_i | (walk_af_i & ~walk_is_inst_i);

assign if_fault_o = i_pf | i_af;
assign if_cause_o = i_pf ? 5'd12 : 5'd1;
assign if_tval_o = if_va_i;
assign if_stall_o = i_miss_i & ~if_fault_o;

assign mem_fault_o = d_pf | d_af;
assign mem_cause_o = d_pf ? (d_is_store_i ? 5'd15 : 5'd13)
                          : (d_is_store_i ? 5'd7 : 5'd5);
assign mem_tval_o = mem_va_i;
assign mem_stall_o = d_miss_i & ~mem_fault_o;
endmodule
