module div_fsm
import mdu_pkg::*;
#(
    // this is a parameter not localparam as it should allow override
    parameter int UNROLL     = 2       // handle 2 iterations per cycle
)(
    input  logic    clk_i,
    input  logic    rst,        // happens once when starting up only, active high

    input  logic    flush_i,    // cancelling an in-flight op
    input  logic    in_valid_i,
    input  logic    out_ready_i,
    input  logic    is_special,

    output logic    in_ready_o,
    output logic    out_valid_o,
    output logic    busy_o,

    output logic    loop_load,
    output logic    loop_iter,
    output logic    out_load,       // tells div_reg_out to load the register
    output logic    special_take    // tells div_reg_out the result is special, skipping ITER entirely
);
    
    // derived from UNROLL, kept in the body (Quartus 20.1 doesn't accept localparam in the header)
    localparam int ITER_CYC  = QUOT_WIDTH / UNROLL;
    localparam int CNT_WIDTH = $clog2(ITER_CYC + 1);    // which is 5 in this case

typedef enum logic [1:0] {IDLE, ITER, POST, DONE} state_e;
state_e curr_state, next_state;

logic [CNT_WIDTH-1:0] cnt;

// state transition (current state needs flip flop transition)
always_ff @(posedge clk_i) begin
    if(rst) begin 
        curr_state <= IDLE;
        cnt <= '0;
    end
    else begin
        curr_state <= next_state;
        // counter loads the default number (16 for our RV 32)
        if(loop_load) cnt <= CNT_WIDTH'(ITER_CYC);
        else if(loop_iter) cnt <= cnt - CNT_WIDTH'(1);  // iterating: -1 from count
    end
end

// next state logic
always_comb begin
    case(curr_state)
        IDLE: begin
            if(in_valid_i & is_special) next_state = DONE;
            else if(in_valid_i & ~is_special) next_state = ITER;
            else next_state = IDLE;
        end
        ITER: begin
            if(cnt == CNT_WIDTH'(1)) next_state = POST;
            else next_state = ITER;
        end
        POST: next_state = DONE;    // always the case
        DONE: begin
            if(out_ready_i) next_state = IDLE;
            else next_state = DONE;
        end
        default: next_state = IDLE;
    endcase
    if(flush_i) next_state = IDLE;
end

// output logic 
always_comb begin
    in_ready_o = 1'b0;  // indicate: divider can accept new instr
    out_valid_o = 1'b0; // means out_reg is holding a result (high in DONE state)
    busy_o = 1'b1;      // default: 1 -> busy unless in IDLE state
    loop_load = 1'b0;   // if 1: prepare for iteration -> capture signals into loop_reg
    loop_iter = 1'b0;   // if 1: keep looping
    out_load = 1'b0;    // if 1: can load the out_reg (fired in handshake cycle(bypass) or in POST)
    special_take = 1'b0; // if 1: when loading, take the special result

    case(curr_state)
        IDLE:begin
            busy_o = 1'b0;
            in_ready_o = 1'b1;
            loop_load    = in_valid_i & ~is_special;    // as next state is ITER: start counting
            special_take = in_valid_i &  is_special;    // as immediately go to DONE -> need to allow output
            out_load     = in_valid_i &  is_special;
        end
        ITER: loop_iter = 1'b1;
        POST: out_load = 1'b1;
        DONE: out_valid_o = 1'b1;
        default: ;
    endcase
end

endmodule
