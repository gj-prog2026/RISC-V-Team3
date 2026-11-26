// this module handles the following cases where the result
// is given by default according to the manual (which follows IEEE754 rules)
// 1. any input is NaN or nv is set
// 2. the product is infinite
// 3. c is infinite
// 4. product is 0 and c is 0
// 5. product is 0 but c isn't
module special_case_logic 
import fpu_pkg::*;
(
    input fp_class_t                class_bits_a,
    input fp_class_t                class_bits_b,
    input fp_class_t                class_bits_c,
    input logic [1:0]               op_sel,
    input logic                     eff_sub,
    input logic                     sign_prod,
    input logic                     sign_c_eff,
    input rnd_mode_e                rnd_mode, // round mode
    input logic [DATA_WIDTH-1:0]    c,
    

    output logic                    is_special,
    output logic                    nv,
    output logic [DATA_WIDTH-1:0]   special_result
);

logic inf_prod;
assign inf_prod = class_bits_a.is_inf | class_bits_b.is_inf;

logic zero_prod;
assign zero_prod = class_bits_a.is_zero | class_bits_b.is_zero;

logic is_mul;
assign is_mul = (op_sel == 2'b10);

logic prod_qnan;
assign prod_qnan = class_bits_a.is_qnan | class_bits_b.is_qnan;

// inf_prod & zero_prod can occur together if one is 0 and the other is infinite 
assign nv = class_bits_a.is_snan | class_bits_b.is_snan | class_bits_c.is_snan | inf_prod & zero_prod | 
     eff_sub & inf_prod & class_bits_c.is_inf & ~prod_qnan;

logic has_qnan;
assign has_qnan = prod_qnan | class_bits_c.is_qnan;

// this is for the case when both the product and c are 0
logic zero_sign;
always_comb begin
    if(is_mul | (eff_sub == 1'b0)) zero_sign = sign_prod;
    else if (rnd_mode == RDN) zero_sign = 1'b1;
    else zero_sign = 1'b0;
end


// the 5 special cases
always_comb begin
    if(has_qnan | nv) begin
        is_special = 1'b1;
        special_result = CANON_NAN;
    end
    else if(inf_prod) begin
        is_special = 1'b1;
        special_result = {sign_prod, 31'h7f800000};
    end
    else if(class_bits_c.is_inf) begin
        is_special = 1'b1;
        special_result = {sign_c_eff, 31'h7f800000};
    end
    else if(zero_prod & class_bits_c.is_zero) begin
        is_special = 1'b1;
        special_result = {zero_sign, 31'd0};
    end
    else if(zero_prod & ~class_bits_c.is_zero) begin
        is_special = 1'b1;
        special_result = {sign_c_eff, c[30:0]};
    end
    else begin
        is_special = 1'b0;
        special_result = 32'd0;
    end
end


endmodule
