// this module determines if the PTE is valid and categorise it
module pte_decode (
    input  logic [31:0] pte_i,
    input  logic        level_i,    // if 1: level-1 PTE, 0: level-0 PTE
    output logic        fault_o,    // page fault
    output logic        is_ptr_o,   // valid pointer (walk can continue in level 0)
    output logic        is_leaf_o,  // valid leaf (translation found)
    output logic        mega_o,    // leaf at level 1: 4 MiB megapage
    output logic [21:0] ppn_o
);
    logic v, r, w, x, u, a, d;

// refer to the manual (section incl. in dev_log)
// "global" bit (bit 5) excluded as not using ASID
// design is to flush the entire TLB each time 
    assign v = pte_i[0];    // valid bit
    assign r = pte_i[1];    // readable
    assign w = pte_i[2];    // writable
    assign x = pte_i[3];    // executable (r, w, x all permission(perm) bits)
    assign u = pte_i[4];    // user-accessible
    assign a = pte_i[6];    // accessed
    assign d = pte_i[7];    // dirty

// refer to the type of PTE as specified by r, w, x and v
    logic ptr_shape;
    logic leaf_shape;

    assign ptr_shape  = v & ~r & ~w & ~x;   // means PTE is a ptr to next level of page table
    assign leaf_shape = v & (r | x) & ~(~r & w);   // otherwise it is a leaf PTE (refer to spec)


// fault cases
    logic invalid;
    logic reserved;
    logic ptr_at_lev0;
    logic misaligned;

    assign invalid    = ~v | (~r & w);
    assign reserved   = ptr_shape & (d | a | u);
    assign ptr_at_lev0  = ptr_shape & ~level_i;
    assign misaligned = leaf_shape & level_i & (pte_i[19:10] != 10'b0);     // PPN[0] = bits 19:10

    assign fault_o   = invalid | reserved | ptr_at_lev0 | misaligned;
    assign is_ptr_o  = ptr_shape & ~fault_o;    // valid ptr
    assign is_leaf_o = leaf_shape & ~fault_o;
    assign mega_o    = is_leaf_o & level_i;     // specified in the spec
    assign ppn_o     = pte_i[31:10];
endmodule
