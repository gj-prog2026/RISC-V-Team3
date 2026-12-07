module div_top
import mdu_pkg::*;
#(
    parameter int UNROLL = 2
)(
    input  logic                    clk_i,
    input  logic                    rst,

    input  logic                    flush_i,

    input  logic                    in_valid_i,
    output logic                    in_ready_o,
    input  logic                    is_rem,
    input  logic                    a_signed,
    input  logic                    b_signed,
    input  logic [DATA_WIDTH-1:0]   a_i,
    input  logic [DATA_WIDTH-1:0]   b_i,
    input  logic [TAG_WIDTH-1:0]    tag_i,

    output logic                    out_valid_o,
    input  logic                    out_ready_i,
    output logic [DATA_WIDTH-1:0]   result_o,
    output logic [TAG_WIDTH-1:0]    tag_o,

    output logic                    busy_o
);


logic    b_zero;
div_zero_detect u_zero_detect (
    .b      (b_i),
    .b_zero (b_zero)
);

//----------- sign logic ---------------//
logic    a_neg;
logic    b_neg;
logic    neg_quot;
logic    neg_rem;

div_sign_logic u_sign_logic (
    .a_signed (a_signed),
    .b_signed (b_signed),
    .sa       (a_i[DATA_WIDTH-1]),
    .sb       (b_i[DATA_WIDTH-1]),
    .b_zero   (b_zero),
    .neg_quot (neg_quot),
    .neg_rem  (neg_rem),
    .a_neg    (a_neg),
    .b_neg    (b_neg)
);

//---------- getting abs values ----------//

logic [DATA_WIDTH-1:0]  abs_a;
logic [DATA_WIDTH-1:0]  abs_b;

div_negate u_neg_a (
    .in  (a_i),
    .neg (a_neg),
    .out (abs_a)
);

div_negate u_neg_b (
    .in  (b_i),
    .neg (b_neg),
    .out (abs_b)
);

//----------- special case ------------//
logic                   is_special;
logic [DATA_WIDTH-1:0]  special_result;

div_special_case u_special_case (
    .is_rem         (is_rem),
    .a              (a_i),
    .abs_a          (abs_a),
    .abs_b          (abs_b),
    .b_zero         (b_zero),
    .is_special     (is_special),
    .special_result (special_result)
);

//------------- FSM --------------------//

logic     loop_load;
logic     loop_iter;
logic     out_load;
logic     special_take;

div_fsm #(
    .UNROLL (UNROLL)
) u_fsm (
    .clk_i        (clk_i),
    .rst          (rst),
    .flush_i      (flush_i),
    .in_valid_i   (in_valid_i),
    .out_ready_i  (out_ready_i),
    .is_special   (is_special),
    .in_ready_o   (in_ready_o),
    .out_valid_o  (out_valid_o),
    .busy_o       (busy_o),
    .loop_load    (loop_load),
    .loop_iter    (loop_iter),
    .out_load     (out_load),
    .special_take (special_take)
);

//----------- loop reg -----------------//
logic [REM_WIDTH-1:0]   part_rem_L;
logic [DATA_WIDTH-1:0]  dividend_quot_L;
logic [DATA_WIDTH-1:0]  divisor_L;
logic                   neg_quot_L;
logic                   neg_rem_L;
logic                   is_rem_L;
logic [TAG_WIDTH-1:0]   tag_L;

// need 3 elements because:
// [0] -> div_step1 -> [1] -> div_step2 -> [2]
logic [REM_WIDTH-1:0]   rem_chain [UNROLL+1] /*verilator split_var*/;
logic [DATA_WIDTH-1:0]  xq_chain  [UNROLL+1] /*verilator split_var*/;

div_loop_reg u_loop_reg (
    .clk_i              (clk_i),
    .loop_load          (loop_load),
    .loop_iter          (loop_iter),
    .abs_a              (abs_a),
    .abs_b              (abs_b),
    .neg_quot           (neg_quot),
    .neg_rem            (neg_rem),
    .is_rem             (is_rem),
    .tag_i              (tag_i),
    .next_part_rem      (rem_chain[UNROLL]),
    .next_dividend_quot (xq_chain[UNROLL]),
    .part_rem_L         (part_rem_L),
    .dividend_quot_L    (dividend_quot_L),
    .divisor_L          (divisor_L),
    .neg_quot_L         (neg_quot_L),
    .neg_rem_L          (neg_rem_L),
    .is_rem_L           (is_rem_L),
    .tag_L              (tag_L)
);

//---------- Generate loop --------------//
// this is basically a for loop
// but it doesn't loop over the elements
// it only runs once to generate the hardware


// 1 cycle goes from [0] to [2]
// hence, at final iteration where last bit ([32]) is handles
// since div_post happen 1 cycle after (go through the loop_reg again)
// the signal will be written to [0]
assign rem_chain[0] = part_rem_L;
assign xq_chain[0]  = dividend_quot_L;

// basically asking it to generate 2 u_step
// now hardware is equivalent to: div_step1 -> div_step2 
// [as if you are instantiating 2 modules by mechanically typing]
genvar i;
generate
    for (i = 0; i < UNROLL; i++) begin : g_step
        div_step u_step (
            .part_rem           (rem_chain[i]),
            .dividend_quot      (xq_chain[i]),
            .divisor            (divisor_L),
            .next_part_rem      (rem_chain[i+1]),
            .next_dividend_quot (xq_chain[i+1])
        );
    end
endgenerate

//------------------ POST ------------------//
logic [DATA_WIDTH-1:0]  post_result;
div_post u_post (
    .neg_rem        (neg_rem_L),
    .neg_quot       (neg_quot_L),
    .is_rem         (is_rem_L),
    .divisor        (divisor_L),
    .quot_final     (dividend_quot_L),
    .part_rem_final (part_rem_L),
    .result         (post_result)
);

div_out_reg u_out_reg (
    .clk_i          (clk_i),
    .out_load       (out_load),
    .special_take   (special_take),
    .tag_L          (tag_L),
    .result         (post_result),
    .special_result (special_result),
    .tag_i          (tag_i),
    .tag_O          (tag_o),
    .result_O       (result_o)
);

endmodule
