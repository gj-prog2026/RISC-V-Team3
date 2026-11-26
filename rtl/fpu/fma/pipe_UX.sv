module pipe_UX 
import fpu_pkg::*;
(
    input logic clk,
    input logic rst,
    input logic en,

    // control that travels with the instruction //
    input  logic             valid_U,
    // rd + int/FP regfile select
    input  logic [5:0]       tag_U,           
    input  rnd_mode_e        rnd_mode_U,

    //  signs (from sign_logic) //
    // used in stage 3 (add_sub)
    input  logic             eff_sub_U,       
    input  logic             sign_prod_U,

    // data //
    input  logic [FULL_MANT_WIDTH-1:0]       mant_a_U,
    input  logic [FULL_MANT_WIDTH-1:0]       mant_b_U,
    input  logic [FULL_MANT_WIDTH-1:0]       mant_c_U,
    input  logic [6:0]                       shamt_U,       // from exp_compare
    input  logic signed [EXP_SIGN_WIDTH-1:0] exp_base_U,     // from exp_compare

    // signal output from special_case_logic //
    input  logic                  is_special_U,
    input  logic [DATA_WIDTH-1:0] special_result_U,
    input  logic                  nv_U,

    // output signals of pipe register //
    output logic             valid_X,
    output logic [5:0]       tag_X,
    output rnd_mode_e        rnd_mode_X,

    output logic             eff_sub_X,
    output logic             sign_prod_X,

    output logic [FULL_MANT_WIDTH-1:0]       mant_a_X,
    output logic [FULL_MANT_WIDTH-1:0]       mant_b_X,
    output logic [FULL_MANT_WIDTH-1:0]       mant_c_X,
    output logic [6:0]                       shamt_X,
    output logic signed [EXP_SIGN_WIDTH-1:0] exp_base_X,

    output logic                  is_special_X,
    output logic [DATA_WIDTH-1:0] special_result_X,
    output logic                  nv_X
);

always_ff @(posedge clk) begin
    if(rst) begin
        valid_X          <= 1'b0;
        tag_X            <= 6'b0;
        rnd_mode_X       <= RNE;
        eff_sub_X        <= 1'b0;
        sign_prod_X      <= 1'b0;
        mant_a_X         <= 24'b0;
        mant_b_X         <= 24'b0;
        mant_c_X         <= 24'b0;
        shamt_X          <= 7'b0;
        exp_base_X       <= 10'sb0;
        is_special_X     <= 1'b0;
        special_result_X <= 32'b0;
        nv_X             <= 1'b0;
    end
    else if(en) begin
        valid_X          <= valid_U;
        tag_X            <= tag_U;
        rnd_mode_X       <= rnd_mode_U;
        eff_sub_X        <= eff_sub_U;
        sign_prod_X      <= sign_prod_U;
        mant_a_X         <= mant_a_U;
        mant_b_X         <= mant_b_U;
        mant_c_X         <= mant_c_U;
        shamt_X          <= shamt_U;
        exp_base_X       <= exp_base_U;
        is_special_X     <= is_special_U;
        special_result_X <= special_result_U;
        nv_X             <= nv_U;
    end
end

endmodule

