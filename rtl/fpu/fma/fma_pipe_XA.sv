module fma_pipe_XA 
import fpu_pkg::*;
(
    input  logic clk,
    input  logic rst,
    input  logic en,

    // control that travels with the instruction //
    input  logic                             valid_X,
    input  logic [5:0]                       tag_X,
    input  rnd_mode_e                        rnd_mode_X,

    // signs (used in stage 3, add_sub) //
    input  logic                             eff_sub_X,
    input  logic                             sign_prod_X,

    // data //
    // from multiply
    input  logic [PROD_WIDTH-1:0]            prod_X,
    // from align_shifter
    input  logic [WINDOW_WIDTH-1:0]          c_al_X,
    // passed through from exp_compare
    input  logic signed [EXP_SIGN_WIDTH-1:0] exp_base_X,

    // signal output from special_case_logic //
    input  logic                             is_special_X,
    input  logic [DATA_WIDTH-1:0]            special_result_X,
    input  logic                             nv_X,

    // output signals of pipe register //
    output logic                             valid_A,
    output logic [5:0]                       tag_A,
    output rnd_mode_e                        rnd_mode_A,

    output logic                             eff_sub_A,
    output logic                             sign_prod_A,

    output logic [PROD_WIDTH-1:0]            prod_A,
    output logic [WINDOW_WIDTH-1:0]          c_al_A,
    output logic signed [EXP_SIGN_WIDTH-1:0] exp_base_A,

    output logic                             is_special_A,
    output logic [DATA_WIDTH-1:0]            special_result_A,
    output logic                             nv_A
);

always_ff @(posedge clk) begin
    if (rst) begin
        valid_A          <= 1'b0;
        tag_A            <= 6'b0;
        rnd_mode_A       <= RNE;
        eff_sub_A        <= 1'b0;
        sign_prod_A      <= 1'b0;
        prod_A           <= '0;
        c_al_A           <= '0;
        exp_base_A       <= '0;
        is_special_A     <= 1'b0;
        special_result_A <= '0;
        nv_A             <= 1'b0;
    end
    else if (en) begin
        valid_A          <= valid_X;
        tag_A            <= tag_X;
        rnd_mode_A       <= rnd_mode_X;
        eff_sub_A        <= eff_sub_X;
        sign_prod_A      <= sign_prod_X;
        prod_A           <= prod_X;
        c_al_A           <= c_al_X;
        exp_base_A       <= exp_base_X;
        is_special_A     <= is_special_X;
        special_result_A <= special_result_X;
        nv_A             <= nv_X;
    end
end


endmodule
