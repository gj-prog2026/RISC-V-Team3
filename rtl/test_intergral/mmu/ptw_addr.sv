// this module outputs the address as found in the page table
// note: satp stands for "supervisor address translation and protection"
module ptw_addr(
    input  logic        level_i,      // 1 = first read, 0 = second
    input  logic [21:0] satp_ppn_i,   // where the root page is (the satp from CSR) (for level 1 read)
    input  logic [21:0] pte_ppn_i,    // pte[31:10] from the walk regs (for level 0 read)
    input  logic [19:0] vpn_i,        // VA[31:12]
    output logic [33:0] pte_addr_o
);
    logic [21:0] base;
    logic [9:0]  index;

    assign base  = level_i ? satp_ppn_i : pte_ppn_i;
    assign index = level_i ? vpn_i[19:10] : vpn_i[9:0];

    // output addr = base + index
    // but because both of the values are scaled already:
    // table starts at (base x 4096); offset = (index x 4) (since a PTE is 4 bytes)
    // then base x 4096 + index x 4 = base x 2^(12) + index x 2^(2)
    // which is equivalent to concatenating them together 
    assign pte_addr_o = {base, index, 2'b00};
endmodule
