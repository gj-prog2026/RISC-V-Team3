// neg_prod is for instr that negate the product e.g. fnmsub => -(a*b) + c
// neg_c is for when the instr is supposed to subtract field c
// e.g. neg_c = 1 for fnmadd: -(a*b) - c

// sign_prod = 1 when product "term" is negative
// i.e. sign_prod = 1 for fnmadd: -(a*b) + c when a*b is positive

// sign_c_eff = 1 when the operation is actually subtracting c even though the instr does not
// i.e. for fadd: a + c but c is -8 for instance, then it's actually a + (-8) => a - 8

// eff_sub is for fused instruction where product is effectively subtracting c from it
module fma_sign_logic (
    input logic  sa,
    input logic  sb,
    input logic  sc,
    input logic  neg_prod,
    input logic  neg_c,

    output logic sign_prod,
    output logic sign_c_eff,
    output logic eff_sub
);

always_comb begin
    sign_prod = sa ^ sb ^ neg_prod;
    sign_c_eff = neg_c ^ sc;
    eff_sub = sign_prod ^ sign_c_eff;
end

endmodule
