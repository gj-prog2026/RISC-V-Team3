module pipe_UX #(
    parameter DATA_WIDTH = 32,
              EXP_SIGN_WIDTH = 10,
              FULL_MAN_WIDTH = 24
)(
    input logic clk,
    input logic rst,
    input logic en,
    input logic [5:0] in_valid_U,
    input logic [2:0] rnd_mode_U,
    input logic eff_sub_U,
    
    // data
    input  logic [23:0]      mant_a_U,
    input  logic [23:0]      mant_b_U,
    input  logic [23:0]      mant_c_U,
    // from exp_compare
    input  logic [6:0]       shamt_U,
    input  logic signed [9:0] exp_base_U

    // output from special_case_logic
    input  logic             is_special_U,
    input  logic [31:0]      special_result_U,
    input  logic             nv_U,

    output logic             valid_X,
    output logic [5:0]       tag_X,
    output rnd_mode_e        rnd_mode_X,

    output logic             eff_sub_X,
    output logic             sign_prod_X,

    output logic [23:0]      mant_a_X,
    output logic [23:0]      mant_b_X,
    output logic [23:0]      mant_c_X,
    output logic [6:0]       shamt_X,
    output logic signed [9:0] exp_base_X,

    output logic             is_special_X,
    output logic [31:0]      special_result_X,
    output logic             nv_X
);

always_ff @(posedge clk) begin
    if(rst) begin
        in_valid_X <= 6'b0;
        rnd_mode_X <= 3'b0;
        eff_sub_X <= 1'b0;
    end
    else if(en) begin
        in_valid_X <= in_valid_U;
        rnd_mode_X <= rnd_mode_U;
        eff_sub_X <= eff_sub_U;
    end
end

endmodule

