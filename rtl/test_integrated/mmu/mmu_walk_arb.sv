// this module decides which TLB: ITLB or DTLB should go first
module mmu_walk_arb (
    input  logic        walker_busy_i,   // ptw_top busy_o

    input  logic        i_miss_i,        // if_en & ~itlb_hit
    input  logic [19:0] i_vpn_i,         // PC[31:12]

    input  logic        d_miss_i,        // mem_en & ~dtlb_hit
    input  logic [19:0] d_vpn_i,         // load/store addr[31:12]
    input  logic        d_is_store_i,

    output logic        req_valid_o,     // to ptw_top
    output logic [19:0] req_vpn_o,
    output logic        req_is_inst_o,
    output logic        req_is_store_o
);

// if both ITLB and DTLB n=miss -> DTLB has the priority of
// getting the walker first as load/store come from MEM stage 
// which is later than FETCH stage
assign req_valid_o = ~walker_busy_i & (i_miss_i | d_miss_i);

assign req_is_inst_o = ~d_miss_i;

assign req_vpn_o = d_miss_i ? d_vpn_i : i_vpn_i;

assign req_is_store_o = d_miss_i & d_is_store_i;
endmodule
