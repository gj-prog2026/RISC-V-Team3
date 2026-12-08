module ptw_fsm(
    input logic clk,
    input logic rst,

    input logic req_valid_i,      // from arbiter: a TLB miss needs walking
    input logic flush_i,          // sfence.vma or pipeline flush: abort

    // from pte_decode
    input logic is_ptr_i,         
    input logic is_leaf_i,        
    input logic fault_i,

    input logic mem_ready_i,      // memory can accept the request from ptw_addr
    input logic mem_rvalid_i,     // memory data is valid this cycle
    input logic mem_err_i,        // error on this PTE read
    
    output logic mem_req_o,        // to memory: request valid pte

    output logic start_o,          // to ptw_regs (the level to start first)
    output logic pte_load_o,
    output logic descend_o,

    output logic busy_o,           // walker not idle (for stall logic)
    output logic refill_o,         // walk done: write TLB
    output logic page_fault_o,
    output logic access_fault_o
);

// notes //
// REQ: state where it's requesting the PTE at ptw_addr from mem
// ABORT_REQ: the state where there is a mem request but because there is a flush at REQ state, need to abort the walk
// because the data there is decided to be discarded but the entire transitions must finish first or else deadlock
// PF: page fault
// AF: access fault (i.e. data is valid but cannot access that addr in mem)
typedef enum logic [3:0] {IDLE, REQ, ABORT_REQ, WAIT, CHECK, DONE, PF, AF, DRAIN} state_e;

state_e curr_state, next_state;

// state transition
always_ff @(posedge clk) begin
    if(rst) curr_state <= IDLE;
    else curr_state <= next_state;

end

// next state logic
always_comb begin
    next_state = curr_state;
    case(curr_state)
        IDLE: if(req_valid_i) next_state = REQ;
        // stays in REQ until memory is ready
        REQ: begin
            if(flush_i && !mem_ready_i) next_state = ABORT_REQ;
            else if(flush_i && mem_ready_i) next_state = DRAIN;
            else if(mem_ready_i) next_state = WAIT;
        end
        ABORT_REQ: begin
            if(mem_ready_i) next_state = DRAIN;
        end
        WAIT: begin
            if(flush_i & mem_rvalid_i) next_state = IDLE;
            else if(flush_i) next_state = DRAIN;
            else if(mem_rvalid_i & mem_err_i) next_state = AF;
            else if(mem_rvalid_i) next_state = CHECK; 
        end
        CHECK: begin
            if(flush_i) next_state = IDLE;
            else if(fault_i) next_state = PF;
            else if(is_ptr_i) next_state = REQ;
            else if(is_leaf_i) next_state = DONE;
        end
        // by deafult, once the current state is DONE, next state goes back to idle
        DONE: next_state = IDLE;

        // similar to EXIT_FAILURE in C - when there is a fault, break
        PF: next_state = IDLE;
        AF: next_state = IDLE;
        DRAIN: if(mem_rvalid_i) next_state = IDLE;

        default: next_state = IDLE;
    endcase
end

// output logic 
always_comb begin
    mem_req_o  = 1'b0;
    start_o    = 1'b0;
    pte_load_o = 1'b0;
    descend_o  = 1'b0;
    refill_o   = 1'b0;
    page_fault_o = 1'b0;
    access_fault_o = 1'b0;

    case(curr_state)
        IDLE: if(req_valid_i) start_o = 1'b1;

        REQ: mem_req_o = 1'b1; // request mem when not flushing

        ABORT_REQ: mem_req_o = 1'b1;

        WAIT: if(mem_rvalid_i & ~mem_err_i & ~flush_i) pte_load_o = 1'b1;

        // this state checks which type of request it is
        CHECK: if(~flush_i & ~fault_i & is_ptr_i) descend_o = 1'b1;

        DONE: if(~flush_i) refill_o = 1'b1;

        PF: if(~flush_i) page_fault_o = 1'b1;     // kill instructions to prevent trap

        AF: if(~flush_i) access_fault_o = 1'b1;

        // doesn't specify outputs at DRAIN as it is the same as initial declarations (all 0)
        default: ;
    endcase
end

assign busy_o = (curr_state != IDLE);

endmodule
