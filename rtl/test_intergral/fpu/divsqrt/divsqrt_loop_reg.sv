// loop_reg: holds the loop state and every signal ITER/POST need
// if load: take start values + side signals from PRE (handshake cycle)
// else if iter: take the result of the last chained step
// else: hold (POST and DONE read the final values)
module divsqrt_loop_reg
import fpu_pkg::*;
(
    input  logic                              clk,
    input  logic                              rst,
    input  logic                              load,
    input  logic                              iter,

    // from PRE (handshake cycle)
    input  logic [DIVSQRT_WIDTH-1:0]          rem_P,
    input  logic [DIVSQRT_WIDTH-1:0]          div_P,
    input  logic signed [EXP_SIGN_WIDTH-1:0]  exp_base_P,
    input  logic                              sign_res_P,
    input  rnd_mode_e                         rnd_mode_P,
    input  logic [5:0]                        tag_P,
    input  logic                              is_sqrt_P,

    // from the last chained step (ITER)
    input  logic [DIVSQRT_WIDTH-1:0]          rem_next,
    input  logic [QUOT_WIDTH-1:0]             quot_next,
    input  logic [QUOT_WIDTH-1:0]             mask_next,

    // outputs
    output logic [DIVSQRT_WIDTH-1:0]          rem_L,
    output logic [DIVSQRT_WIDTH-1:0]          div_L,
    output logic [QUOT_WIDTH-1:0]             quot_L,
    output logic [QUOT_WIDTH-1:0]             mask_L,       // one-hot: bit decided next
    output logic signed [EXP_SIGN_WIDTH-1:0]  exp_base_L,
    output logic                              sign_res_L,
    output rnd_mode_e                         rnd_mode_L,
    output logic [5:0]                        tag_L,
    output logic                              is_sqrt_L     // selects the step subtrahend
);

always_ff @(posedge clk) begin
    if (rst) begin
        rem_L      <= '0;
        div_L      <= '0;
        quot_L     <= '0;
        mask_L     <= '0;
        exp_base_L <= '0;
        sign_res_L <= 1'b0;
        rnd_mode_L <= RNE;
        tag_L      <= '0;
        is_sqrt_L  <= 1'b0;
    end
    else if (load) begin
        rem_L      <= rem_P;
        div_L      <= div_P;
        quot_L     <= '0;
        mask_L     <= QUOT_WIDTH'(1) << (QUOT_WIDTH-1);   // start at bit 25 (weight 2^0)
        exp_base_L <= exp_base_P;
        sign_res_L <= sign_res_P;
        rnd_mode_L <= rnd_mode_P;
        tag_L      <= tag_P;
        is_sqrt_L  <= is_sqrt_P;
    end
    else if (iter) begin
        rem_L  <= rem_next;
        quot_L <= quot_next;
        mask_L <= mask_next;
    end
end

endmodule
