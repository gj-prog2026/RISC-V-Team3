module div_loop_reg
import mdu_pkg::*;
(   // no rst as the hardware only reads the outputs from this reg in ITER and POST state anyway
    // and if going from PRE to ITER and POST stage - need the loop load
    input  logic                    clk_i,

    //---- control (from div_fsm) ----//
    input  logic                    loop_load,      // handshake cycle: load initial values from PRE
    input  logic                    loop_iter,      // ITER: load next values from the step chain

    //---- from PRE (used on loop_load) ----//
    input  logic [DATA_WIDTH-1:0]   abs_a,          // -> dividend_quot (starts at 0)
    input  logic [DATA_WIDTH-1:0]   abs_b,          // -> divisor (held through ITER i.e. unchanged)
    input  logic                    neg_quot,
    input  logic                    neg_rem,
    input  logic                    is_rem,
    input  logic [TAG_WIDTH-1:0]    tag_i,

    //---- from the step chain (used on loop_iter) ----//
    input  logic [REM_WIDTH-1:0]    next_part_rem,
    input  logic [DATA_WIDTH-1:0]   next_dividend_quot,

    //---- register outputs -> go to ITER stage and POST stage----//
    // _L stands for _"L"OOP
    // note: just because the output of register foes to POST stage
    // it doesn't mean the result can be posted already (depends on ready signal)
    output logic [REM_WIDTH-1:0]    part_rem_L,
    output logic [DATA_WIDTH-1:0]   dividend_quot_L,
    output logic [DATA_WIDTH-1:0]   divisor_L,
    output logic                    neg_quot_L,
    output logic                    neg_rem_L,
    output logic                    is_rem_L,
    output logic [TAG_WIDTH-1:0]    tag_L
);

always_ff @(posedge clk_i) begin
    if (loop_load) begin
        // loop state: part_rem = 0, dividend in dividend_quot, |divisor| held
        part_rem_L      <= '0;
        dividend_quot_L <= abs_a;
        divisor_L       <= abs_b;
        // side signals: captured once, held through ITER and POST
        neg_quot_L      <= neg_quot;
        neg_rem_L       <= neg_rem;
        is_rem_L        <= is_rem;
        tag_L           <= tag_i;
    end
    else if (loop_iter) begin
        // only the loop state changes during ITER
        part_rem_L      <= next_part_rem;
        dividend_quot_L <= next_dividend_quot;
    end
end

endmodule
