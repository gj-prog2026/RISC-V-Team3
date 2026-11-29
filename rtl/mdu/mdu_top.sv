module mdu_top
import mdu_pkg::*;
#(
    parameter int UNROLL = 2
)(
    input  logic                    clk_i,
    input  logic                    rst,

    input  logic                    flush_i,

    input  logic                    in_valid_i,
    output logic                    in_ready_o,
    input  mdu_op                   op_i,
    input  logic [DATA_WIDTH-1:0]   a_i,
    input  logic [DATA_WIDTH-1:0]   b_i,
    input  logic [TAG_WIDTH-1:0]    tag_i,

    output logic                    out_valid_o,
    input  logic                    out_ready_i,
    output logic [DATA_WIDTH-1:0]   result_o,
    output logic [TAG_WIDTH-1:0]    tag_o,

    output logic                    busy_o
);

logic   is_rem;
logic   a_signed;
logic   b_signed;
logic   is_mul;
logic   take_high;

mdu_decode u_decode (
    .op        (op_i),
    .is_rem    (is_rem),
    .a_signed  (a_signed),
    .b_signed  (b_signed),
    .is_mul    (is_mul),
    .take_high (take_high)
);

// signals indicating if the divider/multiplier are
// 1. _valid: getting valid input
// 2. _ready: ready to get inputs
logic   div_in_valid;
logic   div_in_ready;
logic   mul_in_valid;
logic   mul_in_ready;

assign div_in_valid = in_valid_i & ~is_mul;
assign mul_in_valid = in_valid_i &  is_mul;
assign in_ready_o   = is_mul ? mul_in_ready : div_in_ready;

//------ flags for divider ----------//
logic                   div_valid;
logic                   div_out_ready;
logic [DATA_WIDTH-1:0]  div_result;
logic [TAG_WIDTH-1:0]   div_tag;
logic                   div_busy;

//------- flags for multiplier -------//
logic                   mul_valid;
logic                   mul_out_ready;
logic [DATA_WIDTH-1:0]  mul_result;
logic [TAG_WIDTH-1:0]   mul_tag;
logic                   mul_busy;

div_top #(
    .UNROLL (UNROLL)
) u_div (
    .clk_i       (clk_i),
    .rst         (rst),
    .flush_i     (flush_i),
    .in_valid_i  (div_in_valid),
    .in_ready_o  (div_in_ready),
    .is_rem      (is_rem),
    .a_signed    (a_signed),
    .b_signed    (b_signed),
    .a_i         (a_i),
    .b_i         (b_i),
    .tag_i       (tag_i),
    .out_valid_o (div_valid),
    .out_ready_i (div_out_ready),
    .result_o    (div_result),
    .tag_o       (div_tag),
    .busy_o      (div_busy)
);

mul_top u_mul (
    .clk_i       (clk_i),
    .rst         (rst),
    .flush_i     (flush_i),
    .in_valid_i  (mul_in_valid),
    .in_ready_o  (mul_in_ready),
    .a_signed    (a_signed),
    .b_signed    (b_signed),
    .take_high   (take_high),
    .a_i         (a_i),
    .b_i         (b_i),
    .tag_i       (tag_i),
    .out_valid_o (mul_valid),
    .out_ready_i (mul_out_ready),
    .result_o    (mul_result),
    .tag_o       (mul_tag),
    .busy_o      (mul_busy)
);

assign out_valid_o   = mul_valid | div_valid;
assign mul_out_ready = out_ready_i;
// may lead to starvation but acceptable as divisiona are not very common
assign div_out_ready = out_ready_i & ~mul_valid;    // prioritise mul, so div output can not be loaded if there is a mul output
assign result_o      = mul_valid ? mul_result : div_result;
assign tag_o         = mul_valid ? mul_tag    : div_tag;

assign busy_o        = div_busy | mul_busy;

endmodule
