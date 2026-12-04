// this module takes a byte written to THR by software
// and send the byte out as a serial frame - one bit at a time 
// so tx_o is 1 bit
module uart_tx(
    input logic         clk,
    input logic         rst,
    input logic         tick_i,     // from uart_baud
    input logic         thr_we_i,   // from uart_reg
    input logic [7:0]   wdata_i,  // from uart_reg
    input logic [6:0]   lcr_frame_i,

    output logic    thre_o,      // THR reg is empty (one byte slot software writes into to send a char)
    output logic    temt_o,      // THR and shift reg both empty (i.e. everything sent)
    output logic    tx_o
);

// remove parity - not needed for booting linux
typedef enum logic [1:0] {IDLE, START, DATA, STOP} state_e;

state_e curr_state, next_state;

// state transition
always_ff @(posedge clk) begin
    if(rst) curr_state <= IDLE;
    else curr_state <= next_state;
end


logic [7:0] shift;

// 16 ticks per bit (1 bit lasts 1/baud_rate) 
// tick pulses every 27 clock cycles (currently) (27/50_000_000)
// there are 16 ticks in 1 bit
logic [3:0] cnt;    // count number of ticks
logic [2:0] bit_idx;    // data bit being sent

logic [7:0] thr;
logic       thr_full;   // indicate whether software has written values into it
logic       load;   // indicate can start loading the value to tx output 
assign load = (curr_state == IDLE) & thr_full & tick_i;

logic bit_done;
assign bit_done = tick_i & (cnt == 4'd15);

// next state logic 
always_comb begin
    next_state = curr_state;
    case(curr_state)
        IDLE: if(load) next_state = START;

        START: if(bit_done) next_state = DATA;

        DATA: if(bit_done & bit_idx == 3'd7) next_state = STOP;

        STOP: if(bit_done) next_state = IDLE;

        default: next_state = IDLE;
    endcase
end

// THR register
always_ff @(posedge clk) begin
    if(rst) begin
        thr <= '0;
        thr_full <= 1'b0;
    end
    else begin
        if(load) thr_full <= 1'b0;
        if(thr_we_i) begin
            thr <= wdata_i;
            thr_full <= 1'b1;
        end
    end
end

// shift register and counter
always_ff @(posedge clk) begin
    if(rst) begin
        shift <= '0;
        cnt <= '0;
        bit_idx <= '0;
    end
    else if(curr_state == IDLE) begin
        cnt <= '0;
        bit_idx <= '0;
        if(load) shift <= thr;  // START state: then begin shifting
    end
    else begin
        if(tick_i) cnt <= cnt + 4'd1;
        if(curr_state == DATA & bit_done) begin
            shift <= shift >> 1;
            bit_idx <= bit_idx + 3'd1;
        end
    end
end

// output logic - determine the bit that can be output
logic tx_bit;
always_comb begin
    case(curr_state)
        START: tx_bit = 1'b0;
        DATA: tx_bit = shift[0];
        default: tx_bit = 1'b1;     // both IDLE and STOP are high
    endcase
end

// put a register to prevent in-between state output (glitch)
// since this signal is leaving the chip
always_ff @(posedge clk) begin
    if(rst) tx_o <= 1'b1;
    else tx_o <= lcr_frame_i[6] ? 1'b0 : tx_bit;
end

assign thre_o = ~thr_full;
assign temt_o = ~thr_full & (curr_state == IDLE);

endmodule
