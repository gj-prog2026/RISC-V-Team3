// This unit supports both f2i and i2f lanes
module conv_top
import fpu_pkg::*;
(
    input  logic                        clk_i,
    input  logic                        rst,
    input  logic                        flush_i,

    input  logic [DATA_WIDTH-1:0]       operand_i,
    input  fpu_op                       op_i,
    input  logic                        op_mod_i,
    input  rnd_mode_e                   rnd_mode_i,
    input  logic [5:0]                  tag_i,
    input  logic                        in_valid_i,
    output logic                        in_ready_o,

    output logic [DATA_WIDTH-1:0]       result_o,
    output logic [4:0]                  status_o,
    output logic [5:0]                  tag_o,
    output logic                        out_valid_o,
    input  logic                        out_ready_i,
    output logic                        busy_o
);

logic                           is_f2i, is_signed;
logic                           sa;
logic [DATA_WIDTH-1:0]          a_inv, a_abs;
logic [CONV_LZC_WIDTH-1:0]      lz_est;
logic [DATA_WIDTH:0]            shifted;
logic [EXP_WIDTH-1:0]           exp_est;
logic                           is_zero;

logic                               f2i_sa;
logic signed [EXP_SIGN_WIDTH-1:0]   f2i_exp;
logic [FULL_MANT_WIDTH-1:0]         f2i_mant;
fp_class_t                          f2i_class;
logic                               f2i_shamt_neg;
logic [CONV_SHAMT_WIDTH-1:0]        f2i_shamt;
logic [DATA_WIDTH-1:0]              f2i_int;
logic                               f2i_g, f2i_sticky;
logic                               f2i_early_nv, f2i_sat_low;

logic                           advance;
logic                           valid_s1, valid_s2;
logic [5:0]                     tag_s1, tag_s2;
rnd_mode_e                      rnd_mode_s1;
logic                           is_f2i_s1;
logic                           sa_s1;
logic [DATA_WIDTH:0]            shifted_s1;
logic [EXP_WIDTH-1:0]           exp_est_s1;
logic                           is_zero_s1;

logic                           is_signed_s1;
logic                           f2i_sa_s1;
logic [DATA_WIDTH-1:0]          f2i_int_s1;
logic                           f2i_g_s1, f2i_sticky_s1;
logic                           f2i_early_nv_s1, f2i_sat_low_s1;

logic                           g, sticky, exp_fix;
logic [MANT_WIDTH-1:0]          mant;
logic [EXP_WIDTH-1:0]           exp_fixed;
logic [DATA_WIDTH-1:0]          i2f_result;
logic                           i2f_nx;

logic                           f2i_round_up;
logic [DATA_WIDTH:0]            f2i_int_rnd;
logic [DATA_WIDTH-1:0]          f2i_result;
logic                           f2i_nv, f2i_nx;

logic [DATA_WIDTH-1:0]          result_s2;
logic [4:0]                     status_s2;

conv_decode u_decode (
    .op         (op_i),
    .op_mod     (op_mod_i),
    .is_signed  (is_signed),
    .is_f2i     (is_f2i)
);

conv_i2f_sign u_i2f_sign (
    .is_signed  (is_signed),
    .a          (operand_i),
    .sa         (sa),
    .a_inv      (a_inv)
);

conv_i2f_abs u_i2f_abs (
    .a_inv      (a_inv),
    .sa         (sa),
    .a_abs      (a_abs)
);

fpu_lzc #(.WIDTH(DATA_WIDTH)) u_i2f_lzc (
    .result     (a_inv),
    .lead_zero  (lz_est)
);

conv_i2f_lshift u_i2f_lshift (
    .a_abs      (a_abs),
    .lz_est     (lz_est),
    .shifted    (shifted)
);

conv_i2f_exp u_i2f_exp (
    .lz_est     (lz_est),
    .exp_est    (exp_est)
);

assign is_zero = (operand_i == '0);

fpu_unpack u_f2i_unpack (
    .val        (operand_i),
    .sign       (f2i_sa),
    .exp        (f2i_exp),
    .mant       (f2i_mant),
    .class_bits (f2i_class)
);

conv_f2i_shamt u_f2i_shamt (
    .exp_signed (f2i_exp),
    .shamt_neg  (f2i_shamt_neg),
    .shamt      (f2i_shamt)
);

conv_f2i_rshift u_f2i_rshift (
    .shamt      (f2i_shamt),
    .mant       (f2i_mant),
    .int_a      (f2i_int),
    .g          (f2i_g),
    .sticky     (f2i_sticky)
);

conv_f2i_early u_f2i_early (
    .shamt_neg  (f2i_shamt_neg),
    .class_a    (f2i_class),
    .sa         (f2i_sa),
    .early_nv   (f2i_early_nv),
    .sat_low    (f2i_sat_low)
);

assign advance     = out_ready_i | ~valid_s2;
assign in_ready_o  = advance;
assign out_valid_o = valid_s2;
assign busy_o      = valid_s1 | valid_s2;

always_ff @(posedge clk_i) begin
    if (rst | flush_i) begin
        valid_s1 <= 1'b0;
        valid_s2 <= 1'b0;
    end else if (advance) begin
        valid_s1 <= in_valid_i;
        valid_s2 <= valid_s1;
    end
end

always_ff @(posedge clk_i) begin
    if (advance) begin
        tag_s1      <= tag_i;
        rnd_mode_s1 <= rnd_mode_i;
        is_f2i_s1   <= is_f2i;
        sa_s1       <= sa;
        shifted_s1  <= shifted;
        exp_est_s1  <= exp_est;
        is_zero_s1  <= is_zero;

        is_signed_s1    <= is_signed;
        f2i_sa_s1       <= f2i_sa;
        f2i_int_s1      <= f2i_int;
        f2i_g_s1        <= f2i_g;
        f2i_sticky_s1   <= f2i_sticky;
        f2i_early_nv_s1 <= f2i_early_nv;
        f2i_sat_low_s1  <= f2i_sat_low;
    end
end

conv_i2f_field u_i2f_field (
    .shifted    (shifted_s1),
    .g          (g),
    .sticky     (sticky),
    .exp_fix    (exp_fix),
    .mant       (mant)
);

conv_i2f_fix u_i2f_fix (
    .exp_fix    (exp_fix),
    .exp_est    (exp_est_s1),
    .exp        (exp_fixed)
);

conv_i2f_rounder u_i2f_rounder (
    .g          (g),
    .sticky     (sticky),
    .is_zero    (is_zero_s1),
    .sa         (sa_s1),
    .rnd_mod    (rnd_mode_s1),
    .exp        (exp_fixed),
    .mant       (mant),
    .nx         (i2f_nx),
    .result     (i2f_result)
);

conv_f2i_round u_f2i_round (
    .rnd_mod    (rnd_mode_s1),
    .sa         (f2i_sa_s1),
    .g          (f2i_g_s1),
    .sticky     (f2i_sticky_s1),
    .int_a      (f2i_int_s1),
    .round_up   (f2i_round_up),
    .int_rnd    (f2i_int_rnd)
);

conv_f2i_sat u_f2i_sat (
    .early_nv   (f2i_early_nv_s1),
    .sat_low    (f2i_sat_low_s1),
    .is_signed  (is_signed_s1),
    .sa         (f2i_sa_s1),
    .g          (f2i_g_s1),
    .sticky     (f2i_sticky_s1),
    .int_rnd    (f2i_int_rnd),
    .result     (f2i_result),
    .nv         (f2i_nv),
    .nx         (f2i_nx)
);

always_ff @(posedge clk_i) begin
    if (advance) begin
        tag_s2    <= tag_s1;
        result_s2 <= is_f2i_s1 ? f2i_result : i2f_result;
        status_s2 <= is_f2i_s1 ? {f2i_nv, 3'b0, f2i_nx} : {4'b0, i2f_nx};
    end
end

assign result_o = result_s2;
assign status_o = status_s2;
assign tag_o    = tag_s2;

endmodule
