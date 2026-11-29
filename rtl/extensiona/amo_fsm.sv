module amo_fsm (
    input  logic        clk,    
    input  logic        rst,  
    input  logic        amo,          // amo = 1 when one of the amo instructions reaches MEM stage
    input  logic        cache_stall,  // cache busy, then wait
    input  logic [31:0] rd_data,  
    output logic        stall,   
    output logic        amo_we,   
    output logic [31:0] old_val   
);

    // Define states
    typedef enum {IDLE, READ, WRITE} my_state;
    my_state current_state, next_state;

    // state registers
    always_ff @(posedge clk)
        if (rst)                current_state <= IDLE;
        else if (!cache_stall)  current_state <= next_state;

    // save old value
    always_ff @(posedge clk)
        if (current_state == READ && !cache_stall)  old_val <= rd_data;

    // next state logic
    always_comb
        case (current_state)
            IDLE:    next_state = amo ? READ : IDLE;
            READ:    next_state = WRITE;
            WRITE:   next_state = IDLE;
            default: next_state = IDLE;
        endcase

    // output logic
    assign stall  = (current_state == IDLE && amo) || (current_state == READ);
    assign amo_we = (current_state == WRITE);
endmodule
