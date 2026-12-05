module uart_rx(
    input  logic        clk,
    input  logic        rst,
    input  logic        tick_i,
    input  logic        rx_i,
    input  logic        loopback_i,
    input  logic        tx_i,
    input  logic        rbr_pop_i,
    input  logic        lsr_rd_i,

    output logic [7:0]  rbr_o,
    output logic        dr_o,   // flags: data ready (indicate there is a byte waiting to be read)
    output logic        oe_o,   // overrun error: new byte arrives when dr still 1
    output logic        fe_o,   // framing error: stop bit is 0 instead of 1 (potentially due to baud mismatch)
    output logic        bi_o    // break interrupt: stop bit 0 and all 8 data bits 0
);

typedef enum logic [1:0] {IDLE, START, DATA, STOP} state_e;
state_e curr_state, next_state;

always_ff @(posedge clk) begin
    if(rst) curr_state <= IDLE;
    else curr_state <= next_state;
end

// mux: chooses where rx listens to - tx or rx_i
logic rx_src;   // raw, unsynchronized bit
assign rx_src = loopback_i ? tx_i : rx_i;  // listens to its own tx if loopback is 1

logic rx_meta;
logic rx_sync;
always_ff @(posedge clk) begin
    if(rst) begin
        // reset to 1 as idle signals are 1
        rx_meta <= 1'b1;
        rx_sync <= 1'b1;
    end
    else begin
        rx_meta <= rx_src;
        rx_sync <= rx_meta;
    end
end

logic [3:0] cnt;    // count number of ticks

logic sample; // sample at 8th tick in START state then sample again every 16 ticks
assign sample = tick_i & (cnt == 4'd7);

logic [2:0] bit_idx;    // data bit being received

// next state logic 
always_comb begin
    next_state = curr_state;
    // all state changes happen at the middle of the bit 
    case(curr_state)
        IDLE: if(~rx_sync) next_state = START;

        // prevent false start -> only if rx_sync is low in the middle of start bit 
        // would it be considered a valid start bit
        START: if(sample) next_state = rx_sync ? IDLE : DATA;

        DATA: if(sample & bit_idx == 3'd7) next_state = STOP;   

        STOP: if(sample) next_state = IDLE; // leave at mid stop bit

        default: next_state = IDLE;
    endcase
end

logic [7:0] shift;

always_ff @(posedge clk) begin
    if(rst) begin
        shift <= '0;
        cnt <= '0;
        bit_idx <= '0;
    end
    else if(curr_state == IDLE) begin
        cnt <= '0;
        bit_idx <= '0;
    end
    else begin
        if(tick_i) cnt <= cnt + 4'd1;
        if(curr_state == DATA & sample) begin
            shift <= {rx_sync, shift[7:1]};
            bit_idx <= bit_idx + 3'd1;
        end
    end
end

logic [7:0] rbr;
logic dr, oe, fe, bi;

// this signal indicates hardware has finished receiving the byte (which is stored in rbr)
logic frame_received;
assign frame_received = (curr_state == STOP) & sample;

// not ue combinational logic to get to output directly
// as the values need to be remembered for each cycle (sice 1 tick takes 27 cycles)
always_ff @(posedge clk) begin
    if(rst) begin
        rbr <= '0;
        dr <= 1'b0;
        oe <= 1'b0;
        fe <= 1'b0;
        bi <= 1'b0;
    end
    else begin
        if (rbr_pop_i) begin
            dr <= '0;   // rbr_pop means the data is being read by software so can drop the wait signal
        end
        if (lsr_rd_i) begin
            oe <= 1'b0; // clears error flag as the software has seen them
            fe <= 1'b0;
            bi <= 1'b0;
        end

        if (frame_received) begin
            // no new byte waiting yet
            if (~dr) rbr <= shift;
            if (dr) oe <= 1'b1;
            if (!rx_sync) fe <= 1'b1;
            if (!rx_sync && shift == 8'h00) bi <= 1'b1;
            dr <= 1'b1;     // data ready to be read by software
        end
    end
end

assign rbr_o = rbr;
assign dr_o  = dr;
assign oe_o  = oe;
assign fe_o  = fe;
assign bi_o  = bi;

endmodule
