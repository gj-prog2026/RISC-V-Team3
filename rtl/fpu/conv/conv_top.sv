// currently this has the i2f lane only for testing
// so that the i2f lane is verified before adding the f2i lane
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

logic                           advance;
logic                           valid_s1, valid_s2;
logic [5:0]                     tag_s1, tag_s2;
rnd_mode_e                      rnd_mode_s1;
logic                           is_f2i_s1;
logic                           sa_s1;
logic [DATA_WIDTH:0]            shifted_s1;
logic [EXP_WIDTH-1:0]           exp_est_s1;
logic                           is_zero_s1;

logic                           g, sticky, exp_fix;
logic [MANT_WIDTH-1:0]          mant;
logic [EXP_WIDTH-1:0]           exp_fixed;
logic [DATA_WIDTH-1:0]          i2f_result;
logic                           i2f_nx;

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

always_ff @(posedge clk_i) begin
    if (advance) begin
        tag_s2    <= tag_s1;
        result_s2 <= i2f_result;
        status_s2 <= {4'b0, i2f_nx};
    end
end

assign result_o = result_s2;
assign status_o = status_s2;
assign tag_o    = tag_s2;

endmodule
