// this is the module that produces one quotient bit
// in every iteration
module divsqrt_step
import fpu_pkg::*;
(
    input  logic [DIVSQRT_WIDTH-1:0]    partial_rem,    // partial remainder
    input  logic [DIVSQRT_WIDTH-1:0]    divisor,
    input  logic [QUOT_WIDTH-1:0]       quotient,
    input  logic                        is_sqrt,
    input  logic [QUOT_WIDTH-1:0]       mask,           // one-hot encoding: marks the bit decided at this step

    output logic [DIVSQRT_WIDTH-1:0]    next_part_rem,  // next partial remainder
    output logic [QUOT_WIDTH-1:0]       next_quot,      // quotient in next iteration
    output logic [QUOT_WIDTH-1:0]       next_mask
);

//------ helper signals ------//
logic [DIVSQRT_WIDTH-1:0]   double_rem;         // drop the shifted out bit
logic [DIVSQRT_WIDTH-1:0]   sqrt_trial_val;     // sqrt: 2Q + next bit = Q followed by 01
logic [DIVSQRT_WIDTH-1:0]   operand;            // what gets added/subtracted: d (div) or T (sqrt)
logic [DIVSQRT_WIDTH-1:0]   sum;
logic                       subtract;
logic                       q_bit;              // quotient bit

// shift left means bring down the next bit
assign double_rem = partial_rem << 1;

assign sqrt_trial_val = {2'b00, quotient, 1'b0} | {3'b000, mask};
assign operand        = is_sqrt ? sqrt_trial_val : divisor;

// if the partial_rem < 0 => add divisor otherwise it's subtracting divisor
// (sqrt always tries a subtraction)
assign subtract = is_sqrt | ~partial_rem[DIVSQRT_WIDTH-1];  // 1: when partial_sum > 0 / sqrt; 0: if partial_sum < 0

// let val = {DIVSQRT_WIDTH{subtract}} -> either all 0s or all 1s
// if all 0s, operand ^ val = operand; if all 1s, operand ^ val = ~operand
// two's complements = ~x + 1
assign sum = double_rem
           + (operand ^ {DIVSQRT_WIDTH{subtract}})     // if subtract = 1 -> XOR with 11...11 which is inverting every bit (needed for two's complement)
           + DIVSQRT_WIDTH'(subtract);

assign q_bit = ~sum[DIVSQRT_WIDTH-1];

//--------- outputs ----------//
// div: non-restoring, always take sum
// sqrt: restoring, keep 2w if the trial value didn't fit
assign next_part_rem = (is_sqrt & ~q_bit) ? double_rem : sum;

// fill Q at the mask position (same result as shifting bits in)
assign next_quot = q_bit ? (quotient | mask) : quotient;
assign next_mask = mask >> 1;

endmodule
