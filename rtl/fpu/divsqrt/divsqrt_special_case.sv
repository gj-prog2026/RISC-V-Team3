// this module handles the flags 
// nv and dz as well as checking if the result is a special case
// (i.e. neither normal nor subnormal)
module divsqrt_special_case
import fpu_pkg::*;
(
    input fp_class_t        class_bits_a,
    input fp_class_t        class_bits_b,
    input logic             is_sqrt,
    input logic             result_sign,
    input logic             sa,     // sign of a (used for sqrt)
    
    output logic                    is_special,
    output logic                    nv, dz,
    output logic [DATA_WIDTH-1:0]   special_result
);

// helper signals for the div branch
logic one_is_qnan;
logic one_is_snan;

logic both_are_zero;
logic both_are_inf;

logic div_by_zero;          // finite non-zero divided by 0
logic div_by_inf;           // anything/inf => return 0

logic dividand_zero;        // 0/finite non-zero => 0
logic dividand_inf;         // inf/anythin => return inf

always_comb begin
    //--- defaults ---//
    is_special = 0;
    nv = 0;
    dz = 0;
    special_result = '0;

    //----------------- helper signals ----------------//
    one_is_qnan = class_bits_a.is_qnan | class_bits_b.is_qnan;
    one_is_snan = class_bits_a.is_snan | class_bits_b.is_snan;
    
    both_are_zero = class_bits_a.is_zero & class_bits_b.is_zero;
    both_are_inf = class_bits_a.is_inf & class_bits_b.is_inf;
    
    div_by_zero = (~class_bits_a.is_zero) & (~class_bits_a.is_inf) & class_bits_b.is_zero;
    div_by_inf = class_bits_b.is_inf;
    
    dividand_zero = class_bits_a.is_zero;
    dividand_inf = class_bits_a.is_inf;

    //------- div/sqrt branches -------//
    if(is_sqrt) begin
        // evaluate sNaN first as qNaN has lower priority and sNaN
        if(class_bits_a.is_snan) begin
            nv = 1'b1;
            is_special = 1'b1;
            special_result = CANON_NAN;
        end
        else if(class_bits_a.is_qnan) begin
            special_result = CANON_NAN;
            is_special = 1'b1;
        end
        // negative number -> invalid
        else if(sa == 1'b1 & (~class_bits_a.is_zero)) begin
            special_result = CANON_NAN;
            is_special = 1'b1;
            nv = 1'b1;
        end
        else if(class_bits_a.is_zero) begin
            is_special = 1'b1;
            special_result = {sa, {(DATA_WIDTH-1){1'b0}}};
        end
        else if(class_bits_a.is_inf & ~sa) begin
            is_special = 1'b1;
            special_result = {1'b0, {(EXP_WIDTH){1'b1}}, {MANT_WIDTH{1'b0}}};
        end
    end
    else begin
        if(one_is_snan) begin
            nv = 1'b1;
            is_special = 1'b1;
            special_result = CANON_NAN;
        end
        else if(one_is_qnan) begin
            is_special = 1'b1;
            special_result = CANON_NAN;
        end
        else if(both_are_zero) begin
            nv = 1'b1;
            is_special = 1'b1;
            special_result = CANON_NAN;
        end
        else if(both_are_inf)begin
            nv = 1'b1;
            is_special = 1'b1;
            special_result = CANON_NAN;
        end
        else if(div_by_zero) begin
            dz = 1'b1;
            is_special = 1'b1;
            special_result = {result_sign, {EXP_WIDTH{1'b1}}, {MANT_WIDTH{1'b0}}};
        end
        else if(div_by_inf)begin
            is_special = 1'b1;
            special_result = {result_sign, {EXP_WIDTH{1'b0}}, {MANT_WIDTH{1'b0}}};
        end
        else if(dividand_zero) begin
            is_special = 1'b1;
            special_result = {result_sign, {EXP_WIDTH{1'b0}}, {MANT_WIDTH{1'b0}}};
        end
        else if(dividand_inf)begin
            is_special = 1'b1;
            special_result = {result_sign, {EXP_WIDTH{1'b1}}, {MANT_WIDTH{1'b0}}};
        end
    end
end

endmodule
