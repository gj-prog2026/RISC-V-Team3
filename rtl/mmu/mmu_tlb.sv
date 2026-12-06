// look up the virtual mem addr translation every cycle
module mmu_tlb#(
    parameter ENTRIES = 16
)(
    input  logic        clk,
    input  logic        rst,
    input  logic        flush_i,

    input  logic [19:0] lookup_vpn_i,
    input  logic        refill_i,
    input  logic [19:0] refill_vpn_i,
    input  logic [21:0] refill_ppn_i,
    input  logic        refill_mega_i,
    input  logic [7:0]  refill_perm_i,

    output logic        hit_o,      // indicates whether the translation is found or not
    output logic [21:0] ppn_o,      // output of physical mem addr
    output logic        mega_o,
    output logic [7:0]  perm_o
);

// number of bits to number the TLB's slots
localparam int IDX_W = $clog2(ENTRIES);

// values stoed in each slot of TLB
logic             valid [ENTRIES];
logic [19:0]      tag   [ENTRIES];
logic [21:0]      ppn   [ENTRIES];
logic             mega  [ENTRIES];
logic [7:0]       perm  [ENTRIES];
logic [IDX_W-1:0] rr_ptr;       // round robin ptr

// indicate can write back to the TLB (no flush in that cycle)
logic do_refill;
assign do_refill = refill_i & ~flush_i;

// this a 16 bit vector with 1 bit per TLB slot
logic [ENTRIES-1:0] match;

always_comb begin
    for (int i = 0; i < ENTRIES; i++) begin
        match[i] = valid[i]
                 & (tag[i][19:10] == lookup_vpn_i[19:10])
                 & (mega[i] | (tag[i][9:0] == lookup_vpn_i[9:0]));  // see if bottom halves are equal
    end
end

// find the lowest matching index
always_comb begin
    hit_o  = 1'b0;
    ppn_o  = '0;
    mega_o = 1'b0;
    perm_o = '0;
    for (int i = ENTRIES - 1; i >= 0; i--) begin
        if (match[i]) begin
            hit_o  = 1'b1;
            ppn_o  = ppn[i];
            mega_o = mega[i];
            perm_o = perm[i];
        end
    end
end

always_ff @(posedge clk) begin
    if (rst | flush_i) begin
        for (int i = 0; i < ENTRIES; i++) valid[i] <= 1'b0;
    end 
    else if (refill_i) begin
        valid[rr_ptr] <= 1'b1;
    end
end

always_ff @(posedge clk) begin
    if (do_refill) begin
        tag [rr_ptr] <= refill_vpn_i;
        ppn [rr_ptr] <= refill_ppn_i;
        mega[rr_ptr] <= refill_mega_i;
        perm[rr_ptr] <= refill_perm_i;
    end
end

always_ff @(posedge clk) begin
    if (rst) begin
        rr_ptr <= '0;
    end 
    else if (do_refill) begin
        // if rr_ptr has reached max -> reset and start counting again from 0
        // otherwise add 1
        rr_ptr <= (rr_ptr == IDX_W'(ENTRIES - 1)) ? '0 : rr_ptr + IDX_W'(1);
    end
end

endmodule
