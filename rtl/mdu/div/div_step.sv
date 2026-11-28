// this module computes the part_rem and dividend_quot
// for next step
// note: this module is purely combinational -> state transition in div_fsm.sv
module div_step 
import mdu_pkg::*;
(
    input  logic [REM_WIDTH-1:0]  part_rem,       // w: partial remainder (signed, 33-bit)
    input  logic [DATA_WIDTH-1:0] dividend_quot,  // xq: upper bits dividend, lower: quotient bits so far 
    input  logic [DATA_WIDTH-1:0] divisor,        // |b|, held constant through ITER

    output logic [REM_WIDTH-1:0]    next_part_rem,
    output logic [QUOT_WIDTH-1:0]   next_dividend_quot  // dividend_quot << 1, newest quotient bit at LSB 
);



// helper signals
logic [REM_WIDTH-1:0] double_rem;
logic [REM_WIDTH-1:0] sum;
logic q;    // the new quotient bit   

// this is the MSB of part_rem and sum
localparam int MSB = REM_WIDTH-1;

always_comb begin
    // this taks in the MSB of dividend quot which is the next bit in division
    double_rem = {part_rem[MSB-1:0], dividend_quot[DATA_WIDTH-1]};    // shift left by 1 bit + pull down

    // first step always subtracts (w starts at 0)
    // the for steps after: check if the part_rem is +/-ve -> if >= 0: can subtract divisor
    // else the previous step subtracted too much so add it back
    // then we check if the subtraction is too much -> if yes: q = 0
    if(part_rem[MSB]) sum = double_rem + (REM_WIDTH)'(divisor);
    else sum = double_rem - REM_WIDTH'(divisor);

    // if the sum is negative: means doesn't fit
    // so q = 0
    q = ~sum[MSB];

    next_part_rem = sum;
    next_dividend_quot = {dividend_quot[DATA_WIDTH-2:0], q};
end

endmodule
