// this module checks the TLB entry's perm bits against access
// before writing it into TLB
module mmu_perm_check(
    input  logic       check_en_i,
    input  logic [7:0] perm_i,
    input  logic [1:0] priv_i,
    input  logic       is_inst_i,
    input  logic       is_store_i,
    input  logic       sum_i,   // permit Supervisor User Memory access
    input  logic       mxr_i,   // make executable readable
    
    output logic       fault_o
);
localparam logic [1:0] PRIV_U = 2'b00;
localparam logic [1:0] PRIV_S = 2'b01;

logic r, w, x, u, a, d;
assign r = perm_i[1];
assign w = perm_i[2];
assign x = perm_i[3];
assign u = perm_i[4];
assign a = perm_i[6];
assign d = perm_i[7];

// check if action is load
logic is_load;
assign is_load = ~is_inst_i & ~is_store_i;

logic u_fault;

// fault when need to execute file but ~x
// target faults when fetch/ load/ store are unsuccessful
logic rwx_fault;    
logic ad_fault;

assign u_fault = ((priv_i == PRIV_U) & ~u) 
                 | ((priv_i == PRIV_S) & u
                 & (is_inst_i | ~sum_i));

assign rwx_fault = (is_inst_i & ~x)
                 | (is_load & ~(r | (mxr_i & x)))
                 | (is_store_i & ~w);

assign ad_fault  = ~a | (is_store_i & ~d);

// indicates if any of the checks failed (for a translated TLB hit only)
assign fault_o =  check_en_i & (u_fault | rwx_fault | ad_fault);
endmodule
