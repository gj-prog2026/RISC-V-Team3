// this is the module that produces one quotient bit
// in every iteration
module divsqrt_step
import fpu_pkg::*;
(
    input logic [DIVSQRT_WIDTH-1:0]     partial_rem,    // partial remainder
    input logic [DIVSQRT_WIDTH-1:0]     divisor,
    input logic [QUOT_WIDTH-1:0]        quotient,
    input logic                         is_sqrt,
    input logic [QUOTE_WIDTH-1:0]       mask,   //one-hot encoding: marks the bit decided at this step

    output logic [DIVSQRT_WIDTH-1:0]    next_part_rem,  // next partial remainder
    output logic [QUOT_WIDTH-1:0]       next_quot,      // quotient in next iteration
    output logic [QUOTE_WIDTH-1:0]      next_mask
);

//------ helper signals ------//
logic [DIVSQRT_WIDTH-1:0]     double_rem;   // drop the shifted out bit
logic   carry;
logic   q_bit;      // quotient bit

logic [DIVSQRT_WIDTH-1:0]     sqrt_trial_val;
assign sqrt_trial_val = {2'b00, quotient, 1'b0} | {3'b000, mask};


// shift left means bring down the next bit
assign double_rem = partial_rem << 1;
// if the partial_rem < 0 => add divisor otherwise it's subtracting divisor
assign carry = ~partial_rem[DIVSQRT_WIDTH-1];

//--------- outputs ----------//
// let val = {DIVSQRT_WIDTH{carry}} -> either all 0s or all 1s
// if all 0s, divisor ^ val = d; if all 1s, divisor ^ val = ~divisor
// two's complements = ~x + 1
assign next_part_rem = double_rem 
                       + (divisor ^ {DIVSQRT_WIDTH{carry}})     // this expression gives +/- divisor
                       + DIVSQRT_WIDTH'(carry);

assign q_bit = ~next_part_rem[DIVSQRT_WIDTH-1];
assign next_quot = {quotient[QUOT_WIDTH-2:0], q_bit};


endmodule
