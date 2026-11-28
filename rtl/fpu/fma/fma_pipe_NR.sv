module fma_pipe_NR
import fpu_pkg::*;
(
    input  logic clk,
    input  logic rst,
    input  logic en,

    // control that travels with the instruction //
    input  logic                             valid_N,
    // rd + int/FP regfile select
    input  logic [5:0]                       tag_N,
    input  rnd_mode_e                        rnd_mode_N,

    // data //
    // from normaliser
    input  logic [FULL_MANT_WIDTH-1:0]       mant_result_N,
    input  logic                             g_N,
    input  logic                             r_N,
    input  logic                             s_N,
    // from shift_exp
    input  logic signed [EXP_SIGN_WIDTH-1:0] exp_result_N,
    // passed through from add_sub (used by rounder)
    input  logic                             result_sign_N,
    input  logic                             result_zero_N,

    // signal output from special_case_logic //
    input  logic                             is_special_N,
    input  logic [DATA_WIDTH-1:0]            special_result_N,
    input  logic                             nv_N,

    // output signals of pipe register //
    output logic                             valid_R,
    output logic [5:0]                       tag_R,
    output rnd_mode_e                        rnd_mode_R,

    output logic [FULL_MANT_WIDTH-1:0]       mant_result_R,
    output logic                             g_R,
    output logic                             r_R,
    output logic                             s_R,
    output logic signed [EXP_SIGN_WIDTH-1:0] exp_result_R,
    output logic                             result_sign_R,
    output logic                             result_zero_R,

    output logic                             is_special_R,
    output logic [DATA_WIDTH-1:0]            special_result_R,
    output logic                             nv_R
);

always_ff @(posedge clk) begin
    if (rst) begin
        valid_R          <= 1'b0;
        tag_R            <= 6'b0;
        rnd_mode_R       <= RNE;
        mant_result_R    <= '0;
        g_R              <= 1'b0;
        r_R              <= 1'b0;
        s_R              <= 1'b0;
        exp_result_R        <= '0;
        result_sign_R    <= 1'b0;
        result_zero_R    <= 1'b0;
        is_special_R     <= 1'b0;
        special_result_R <= '0;
        nv_R             <= 1'b0;
    end
    else if (en) begin
        valid_R          <= valid_N;
        tag_R            <= tag_N;
        rnd_mode_R       <= rnd_mode_N;
        mant_result_R    <= mant_result_N;
        g_R              <= g_N;
        r_R              <= r_N;
        s_R              <= s_N;
        exp_result_R     <= exp_result_N;
        result_sign_R    <= result_sign_N;
        result_zero_R    <= result_zero_N;
        is_special_R     <= is_special_N;
        special_result_R <= special_result_N;
        nv_R             <= nv_N;
    end
end

endmodule
