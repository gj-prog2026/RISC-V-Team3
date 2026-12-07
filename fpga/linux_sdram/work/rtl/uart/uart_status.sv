// this module outputs the status (interrupt / line bit status)
// mainly for telling the software what to do
module uart_status(
    input  logic        clk,
    input  logic        rst,

    // from uart_rx
    input  logic        dr_i,
    input  logic        oe_i,
    input  logic        fe_i,
    input  logic        bi_i,

    // from uart_tx
    input  logic        thre_i,
    input  logic        temt_i,

    // from uart_reg
    input  logic [3:0]  ier_i,
    input  logic        iir_rd_i,
    input  logic        thr_we_i,

    output logic [7:0]  lsr_o,  // along with iir_o go back to uart_reg
    output logic [7:0]  iir_o,
    output logic        irq_o   // tells PLIC the UART needs interrupt servicing
);

// MSB originally should be FIFOerr (0 here since did not set up FIFO)
// this is the line status reg, telling software of the UART's status
assign lsr_o = {1'b0, temt_i, thre_i, bi_i, fe_i, 1'b0, oe_i, dr_i};

// an interrupt is serviced when the thr register becomes available (i.e. empty)
// which means thre needs to be 1
// this is the interrupt method where CPU can handle other task instead of polling
// only giving the UART the next byte (letter) when interrupted
logic thre_prev, ier1_prev; // ier1: bit 1 in IER which enables interrupt
always_ff @(posedge clk) begin
    if(rst) begin
        thre_prev <= 1'b1;      // TX is idle after reset (THRE = 1) (ready to take new val)
        ier1_prev <= 1'b0;      // IER resets to 0
    end
    else begin
        thre_prev <= thre_i;
        ier1_prev <= ier_i[1];
    end
end

// each _rise signal detects the change in edge
// either one will tell CPU to check the UART
logic thre_rise, ier1_rise;
assign thre_rise = thre_i    & ~thre_prev;  // THR just became empty
assign ier1_rise = ier_i[1]  & ~ier1_prev;  // THRE interrupt just enabled


logic thre_int;
logic [3:0] id;     // reason why UART is trapping into CPU for interrupt
always_ff @(posedge clk) begin
    if(rst) thre_int <= 1'b0;
    else begin
        if (thr_we_i | (iir_rd_i & (id == 4'b0010))) thre_int <= 1'b0;
        if (thre_rise | (ier1_rise & thre_i)) thre_int <= 1'b1;
    end
end

// defined in 16550 data sheet
// ier bit correspond to software asking for this condition
always_comb begin
    if((oe_i | fe_i | bi_i) & ier_i[2]) id = 4'b0110;
    else if(dr_i & ier_i[0]) id = 4'b0100;
    else if(ier_i[1] & thre_int) id = 4'b0010;
    else id = 4'b0001;
end

assign iir_o = {4'b0000, id};    // no FIFOs so upper bits all 0
assign irq_o = ~id[0];      // since id = 1 when there is nothing pending

endmodule
