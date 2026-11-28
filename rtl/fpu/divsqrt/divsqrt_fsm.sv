module divsqrt_fsm 
import fpu_pkg::*;
#(
    parameter  int UNROLL    = 2,   // i.e. 2 add/sub op per cycle
    localparam int ITER_CYC  = DIVSQRT_ITERS / UNROLL,     // 13
    localparam int CNT_WIDTH = $clog2(ITER_CYC + 1)        // 4
)
(
    input logic     clk,
    input logic     rst,
    input logic     in_valid_i,   // directly from fpu core
    input logic     is_special,
    input logic     out_ready_i,
    input logic     flush_i,

    // iter here tells the loop_reg to take the part_rem 
    // and quotient this cycle
    output logic    loop_iter,
    output logic    loop_load,
    output logic    out_load,
    output logic    in_ready_o,
    output logic    out_valid_o,
    output logic    busy_o
);

// define the states for the multicycle divsqrt unit's FSM
typedef enum logic [1:0] {IDLE, ITER, POST, DONE} state_e;
state_e curr_state, next_state;

// counter
logic [CNT_WIDTH-1:0] cnt;      // count down from 13

//----- state transition -----//
always_ff @ (posedge clk) begin
    if(rst) begin
        curr_state <= IDLE;
        cnt <= '0;
    end
    else begin
        curr_state <= next_state;
        if(loop_load) cnt <= CNT_WIDTH'(ITER_CYC);
        else if(loop_iter) cnt <= cnt - CNT_WIDTH'(1);
    end
end

//---------------- next state logic --------------//
always_comb begin
    case(curr_state)
        IDLE: begin
            if(in_valid_i & is_special) next_state = DONE;
            else if(in_valid_i & ~is_special) next_state = ITER;
            else next_state = IDLE;
        end
        ITER: begin
            // iteration stops at cnt == 1
            // cuz loop_load sets cnt at the end of IDLE
            // 1st iter -> cnt = 13 .. 13th iter -> cnt = 1
            if(cnt == CNT_WIDTH'(1)) next_state = POST;
            else next_state = ITER;
        end
        POST: begin
            next_state = DONE;     // always the case so no conditionals
        end
        DONE: begin
            if(out_ready_i) next_state = IDLE;
            else next_state = DONE;
        end
        default: next_state = curr_state;
    endcase
    // this should overwrite the state derived from case
    if(flush_i) next_state = IDLE;
end

//--------------- output logic ---------------//
always_comb begin
    in_ready_o  = 1'b0;
    loop_load   = 1'b0;
    loop_iter   = 1'b0;
    out_load    = 1'b0;
    out_valid_o = 1'b0;
    busy_o      = (curr_state != IDLE);
    case(curr_state)
        IDLE: begin
            in_ready_o = 1'b1;
            loop_load = in_valid_i & ~is_special;
            out_load = in_valid_i & is_special;
        end
        ITER: loop_iter = 1'b1;
        POST: out_load = 1'b1;
        DONE: out_valid_o = 1'b1;
    endcase
end

endmodule
