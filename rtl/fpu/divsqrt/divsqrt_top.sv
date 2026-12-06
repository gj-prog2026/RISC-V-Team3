// divsqrt_top: multicycle RV32F div/sqrt unit
// radix-2 non-restoring, UNROLL steps per cycle
// IDLE (PRE runs in handshake cycle) -> ITER x (DIVSQRT_ITERS/UNROLL) -> POST -> DONE
module divsqrt_top
import fpu_pkg::*;
#(
    parameter int UNROLL = 2            // steps per cycle; must divide DIVSQRT_ITERS (26)
)
(
    input  logic                  clk,
    input  logic                  rst,

    // input (from FPU dispatch / CPU core)
    input  logic [DATA_WIDTH-1:0] operands_i [3], // [0] = rs1, [1] = rs2, [2] unused
    input  fpu_op                 op_i,           // DIV or SQRT
    input  logic                  op_mod_i,       // unused, kept for a uniform unit interface
    input  rnd_mode_e             rnd_mode_i,
    input  logic [5:0]            tag_i,
    input  logic                  in_valid_i,
    input  logic                  out_ready_i,
    input  logic                  flush_i,

    // output (to FPU arbiter / CPU core)
    output logic [DATA_WIDTH-1:0] result_o,
    output logic [4:0]            status_o,       // {NV, DZ, OF, UF, NX}
    output logic [5:0]            tag_o,
    output logic                  out_valid_o,
    output logic                  in_ready_o,
    output logic                  busy_o
);

//---------- PRE: runs combinationally in the handshake cycle (suffix _P) ----------//

logic is_sqrt_P;

divsqrt_decode op_decode_P(
    .op(op_i),
    .is_sqrt(is_sqrt_P)
);


logic [FULL_MANT_WIDTH-1:0]       mant_a_P, mant_b_P;
logic signed [EXP_SIGN_WIDTH-1:0] exp_a_P, exp_b_P;
logic                             sign_a_P, sign_b_P;
fp_class_t                        class_bits_a_P, class_bits_b_P;

fpu_unpack unpack_a_P(
    .val(operands_i[0]),
    // output
    .mant(mant_a_P),
    .exp(exp_a_P),
    .sign(sign_a_P),
    .class_bits(class_bits_a_P)
);

fpu_unpack unpack_b_P(
    .val(operands_i[1]),
    // output
    .mant(mant_b_P),
    .exp(exp_b_P),
    .sign(sign_b_P),
    .class_bits(class_bits_b_P)
);


logic sign_res_P;

divsqrt_sign_logic sign_logic_P(
    .sa(sign_a_P),
    .sb(sign_b_P),
    .is_sqrt(is_sqrt_P),
    // output
    .sign_result(sign_res_P)
);


logic pre_shift_P;

divsqrt_pre_shift_sel pre_shift_sel_P(
    .is_sqrt(is_sqrt_P),
    .mant_a(mant_a_P),
    .mant_b(mant_b_P),
    .ea(exp_a_P),
    // output
    .pre_shift_sel(pre_shift_P)
);


logic signed [EXP_SIGN_WIDTH-1:0] exp_base_P;

divsqrt_exp_unit exp_unit_P(
    .is_sqrt(is_sqrt_P),
    .pre_shift_sel(pre_shift_P),
    .ea(exp_a_P),
    .eb(exp_b_P),
    // output
    .exp_base(exp_base_P)
);


logic                  is_special_P;
logic                  nv_P, dz_P;
logic [DATA_WIDTH-1:0] special_result_P;

divsqrt_special_case special_case_P(
    .class_bits_a(class_bits_a_P),
    .class_bits_b(class_bits_b_P),
    .is_sqrt(is_sqrt_P),
    .result_sign(sign_res_P),
    .sa(sign_a_P),
    // output
    .is_special(is_special_P),
    .nv(nv_P),
    .dz(dz_P),
    .special_result(special_result_P)
);


// start values for the loop (29-bit: sign, 3 int, 25 frac)
// option B: w[0] = pre-shifted operand / 2 (same for div and sqrt)
logic [DIVSQRT_WIDTH-1:0] part_rem_P, divisor_P;

assign part_rem_P = pre_shift_P ? {3'b000, mant_a_P, 2'b00}     // m_a
                          : {4'b0000, mant_a_P, 1'b0};    // m_a >> 1
assign divisor_P = {3'b000, mant_b_P, 2'b00};

//------------------- FSM ------------------------//

logic loop_load, loop_iter, out_load;

divsqrt_fsm #(.UNROLL(UNROLL)) u_fsm(
    .clk(clk),
    .rst(rst),
    .in_valid_i(in_valid_i),
    .is_special(is_special_P),
    .out_ready_i(out_ready_i),
    .flush_i(flush_i),
    // output
    .loop_iter(loop_iter),
    .loop_load(loop_load),
    .out_load(out_load),
    .in_ready_o(in_ready_o),
    .out_valid_o(out_valid_o),
    .busy_o(busy_o)
);



//------------------ loop_reg: loop state + side signals (suffix _L) --------------//

logic [DIVSQRT_WIDTH-1:0]         rem_L, div_L;
logic [QUOT_WIDTH-1:0]            quot_L;
logic [QUOT_WIDTH-1:0]            mask_L;
logic signed [EXP_SIGN_WIDTH-1:0] exp_base_L;
logic                             sign_res_L;
rnd_mode_e                        rnd_mode_L;
logic [5:0]                       tag_L;
logic                             is_sqrt_L;

// outputs of the chained steps
// split_var: each element is a separate wire (stops Verilator's false UNOPTFLAT loop)
logic [DIVSQRT_WIDTH-1:0] rem_chain  [UNROLL+1] /*verilator split_var*/;
logic [QUOT_WIDTH-1:0]    quot_chain [UNROLL+1] /*verilator split_var*/;
logic [QUOT_WIDTH-1:0]    mask_chain [UNROLL+1] /*verilator split_var*/;

divsqrt_loop_reg u_loop_reg(
    .clk(clk),
    .rst(rst),
    .load(loop_load),
    .iter(loop_iter),

    // from PRE
    .rem_P(part_rem_P),
    .div_P(divisor_P),
    .exp_base_P(exp_base_P),
    .sign_res_P(sign_res_P),
    .rnd_mode_P(rnd_mode_i),
    .tag_P(tag_i),
    .is_sqrt_P(is_sqrt_P),

    // from the last chained step
    .rem_next(rem_chain[UNROLL]),
    .quot_next(quot_chain[UNROLL]),
    .mask_next(mask_chain[UNROLL]),

    // outputs
    .rem_L(rem_L),
    .div_L(div_L),
    .quot_L(quot_L),
    .mask_L(mask_L),
    .exp_base_L(exp_base_L),
    .sign_res_L(sign_res_L),
    .rnd_mode_L(rnd_mode_L),
    .tag_L(tag_L),
    .is_sqrt_L(is_sqrt_L)
);



//--------- ITER: UNROLL chained divsqrt_step copies (combinational) ----------------//
// generate loop: [0] -> [1] -> [2] (each iter is 1 transition)
// so 1 cycle has 2 iterations
// [0] = current loop_reg value (chain input every cycle) -> value output from loop_reg
// hence, [0] is also the value we process to get sticky bit/ fix up and reach final result
// [2] -> goes back into the loop_reg
assign rem_chain[0]  = rem_L;
assign quot_chain[0] = quot_L;
assign mask_chain[0] = mask_L;

genvar k;
generate
    for (k = 0; k < UNROLL; k++) begin : g_step      // used genvar k as it was required for the loop
        divsqrt_step u_step(
            .partial_rem(rem_chain[k]),
            .divisor(div_L),
            .quotient(quot_chain[k]),
            .is_sqrt(is_sqrt_L),
            .mask(mask_chain[k]),
            // output
            .next_part_rem(rem_chain[k+1]),
            .next_quot(quot_chain[k+1]),
            .next_mask(mask_chain[k+1])
        );
    end
endgenerate


//---------- POST: sticky, subnormal shift, round (reads loop_reg) -------------//


logic signed [EXP_SIGN_WIDTH-1:0] exp_result_R;
logic [FULL_MANT_WIDTH-1:0]       mant_result_R;
logic                             g_R, r_R, s_R;

divsqrt_post post_R(
    .partial_rem(rem_L),
    .divisor(div_L),
    .quotient(quot_L),
    .exp_base(exp_base_L),
    // output
    .exp_result(exp_result_R),
    .mant_result(mant_result_R),
    .g(g_R),
    .r(r_R),
    .s(s_R)
);


logic [DATA_WIDTH-1:0] rnd_result_R;
logic [2:0]            rnd_flags_R;     // {OF, UF, NX}

fpu_rounder rounder_R(
    .exp_result(exp_result_R),
    .rnd_mode(rnd_mode_L),
    .result_sign(sign_res_L),
    .result_zero(1'b0),             // non-special quotient is never zero
    .mant_result(mant_result_R),
    .g(g_R),
    .r(r_R),
    .s(s_R),
    // output
    .result(rnd_result_R),
    .flags(rnd_flags_R)
);



//--------------out_reg: holds the result through DONE (suffix _O)---------------//

// out_load is high in two cases:
// handshake cycle (bypass the loop) with a special case -> take PRE's special result
// POST (due to normal case - go through the iterations)-> take the rounded result
logic special_take;
assign special_take = in_valid_i & in_ready_o & is_special_P;

logic [DATA_WIDTH-1:0] result_sel;
logic [4:0]            status_sel;
logic [5:0]            tag_sel;

assign result_sel = special_take ? special_result_P : rnd_result_R;
assign status_sel = special_take ? {nv_P, dz_P, 3'b000} : {2'b00, rnd_flags_R};
assign tag_sel    = special_take ? tag_i : tag_L;

divsqrt_out_reg u_out_reg(
    .clk(clk),
    .rst(rst),
    .en(out_load),

    .result_R(result_sel),
    .status_R(status_sel),
    .tag_R(tag_sel),

    .result_O(result_o),
    .status_O(status_o),
    .tag_O(tag_o)
);

endmodule
