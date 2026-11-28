module fma_pipe_AN
import fpu_pkg::*;
(
    input  logic clk,
    input  logic rst,
    input  logic en,

    // control that travels with the instruction //
    input  logic                             valid_A,
    // rd + int/FP regfile select
    input  logic [5:0]                       tag_A,
    input  rnd_mode_e                        rnd_mode_A,

    // data //
    // from add_sub
    input  logic [SUM_WIDTH-1:0]             result_A,
    input  logic                             result_sign_A,
    input  logic                             result_zero_A,
    // passed through from exp_compare (used in stage 4)
    input  logic signed [EXP_SIGN_WIDTH-1:0] exp_base_A,

    // signal output from special_case_logic //
    input  logic                             is_special_A,
    input  logic [DATA_WIDTH-1:0]            special_result_A,
    input  logic                             nv_A,

    // output signals of pipe register //
    output logic                             valid_N,
    output logic [5:0]                       tag_N,
    output rnd_mode_e                        rnd_mode_N,

    output logic [SUM_WIDTH-1:0]             result_N,
    output logic                             result_sign_N,
    output logic                             result_zero_N,
    output logic signed [EXP_SIGN_WIDTH-1:0] exp_base_N,

    output logic                             is_special_N,
    output logic [DATA_WIDTH-1:0]            special_result_N,
    output logic                             nv_N
);

always_ff @(posedge clk) begin
    if (rst) begin
        valid_N          <= 1'b0;
        tag_N            <= 6'b0;
        rnd_mode_N       <= RNE;
        result_N         <= '0;
        result_sign_N    <= 1'b0;
        result_zero_N    <= 1'b0;
        exp_base_N       <= '0;
        is_special_N     <= 1'b0;
        special_result_N <= '0;
        nv_N             <= 1'b0;
    end
    else if (en) begin
        valid_N          <= valid_A;
        tag_N            <= tag_A;
        rnd_mode_N       <= rnd_mode_A;
        result_N         <= result_A;
        result_sign_N    <= result_sign_A;
        result_zero_N    <= result_zero_A;
        exp_base_N       <= exp_base_A;
        is_special_N     <= is_special_A;
        special_result_N <= special_result_A;
        nv_N             <= nv_A;
    end
end

endmodule
