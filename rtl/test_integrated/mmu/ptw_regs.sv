// this module stores the data of the walk in progress in TLB
// because ptw_addr and pte_decode are combinational
// but the logic for when to update/ hold depends on ptw_fsm
module ptw_regs(
    input  logic        clk,
    input  logic        rst,

    input  logic        start_i,    // if 1: indicates a walk begins
    input  logic        pte_load_i, // if 1: memory has returned a PTE
    input  logic        descend_i,  // if 1: PTE is a ptr -> need to go to level 0

    input  logic [19:0] vpn_i,      // VPN of the access that missed (from arbiter)
    input  logic        is_inst_i,  // if 1: instruction fetch (ITLB miss)
    input  logic        is_store_i, // if 1: store/ AMO/ SC (for fault causes)
    input  logic [31:0] rdata_i,    // data returned by memory

    output logic [19:0] vpn_o,      // ptw_addr will pick VPN[1] or VPN[0]
    output logic        is_inst_o,  
    output logic        is_store_o,
    output logic        level_o,
    output logic [31:0] pte_o
);

    always_ff @(posedge clk) begin
        if (rst) begin
            vpn_o <= '0;
            is_inst_o <= 1'b0;
            is_store_o <= 1'b0;
            level_o <= 1'b1;      // since default is lev 1 for root table
            pte_o <= '0;
        end 
        else begin
            if (start_i) begin
                vpn_o <= vpn_i;
                is_inst_o <= is_inst_i;
                is_store_o <= is_store_i;
                level_o <= 1'b1;
            end
            // case where PTE is a ptr and next read is from level 0 TLB
            if (descend_i) level_o <= 1'b0;
            
            // memory data arrived -> hold the value until pte_decode and ptw_addr are done
            if (pte_load_i) pte_o <= rdata_i;   
        end
    end

endmodule
