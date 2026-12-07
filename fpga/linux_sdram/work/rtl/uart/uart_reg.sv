module uart_reg#(
    parameter BYTE_WIDTH = 8        //parameter, not localparam: Quartus 20.1 rejects localparam in the header
)(
    input logic clk,
    input logic rst,
    input logic rd_en_i,
    input logic wr_en_i,
    input logic [2:0]   offset_i,   // addr[4:2]
    input logic [BYTE_WIDTH-1:0]   wdata_i,

    // inputs of read mux //
    input  logic [BYTE_WIDTH-1:0]  rbr_i,  // receive buffer
    input  logic [BYTE_WIDTH-1:0]  iir_i,  // interrupt id reg
    input  logic [BYTE_WIDTH-1:0]  lsr_i,  // line status register
    input  logic [BYTE_WIDTH-1:0]  msr_i,  // modem status (modem: modulator - demodulator) mainly constant for DELite which doesn't have modem

    // write pulses //
    output logic        thr_we_o,
    output logic        fcr_we_o,
    output logic [BYTE_WIDTH-1:0]  wbyte_o,

    output logic        rbr_pop_o,
    output logic        lsr_rd_o,
    output logic        iir_rd_o,

    output logic [2*BYTE_WIDTH-1:0] divisor_o,      // {DLM, DLL} to the baud generator
    output logic [BYTE_WIDTH-2:0]   lcr_frame_o,
    output logic [3:0]  ier_o,
    output logic        loopback_o,

    output logic [BYTE_WIDTH-1:0]  rdata_byte_o
);

// registers in the UART
logic [BYTE_WIDTH-1:0]   dll;
logic [BYTE_WIDTH-1:0]   ier;
logic [BYTE_WIDTH-1:0]   dlm;
logic [BYTE_WIDTH-1:0]   lcr;    // line control register (the bits stored there are the formatting of each serial frame)
logic [BYTE_WIDTH-1:0]   mcr;
logic [BYTE_WIDTH-1:0]   scr;

logic   dlab;
assign dlab = lcr[BYTE_WIDTH-1];

logic we_thr, we_dll, we_ier, we_dlm, we_fcr, we_lcr, we_mcr, we_scr;
assign we_thr = wr_en_i & (offset_i == 3'b0) & ~dlab;
assign we_dll = wr_en_i & (offset_i == 3'b0) & dlab;
assign we_ier = wr_en_i & (offset_i == 3'b001) & ~dlab;
assign we_dlm = wr_en_i & (offset_i == 3'b001) & dlab;

assign we_fcr = wr_en_i & (offset_i == 3'b010);
assign we_lcr = wr_en_i & (offset_i == 3'b011);
assign we_mcr = wr_en_i & (offset_i == 3'b100);
assign we_scr = wr_en_i & (offset_i == 3'b111);

always_ff @(posedge clk) begin
    // reset only the stored registers i.e. the ones with enable signal declared above (except fcr)
    if(rst) begin
        lcr <= '0;
        ier <= '0;
        mcr <= '0;
        scr <= '0;

        // note: baud rate = clk freq / (16 x divisor)
        // assume 50 MHz for now (oscillator freq for DE10 Lite)
        dll <= BYTE_WIDTH'(27);  // lower byte of divisor (115200 for baud generator)
        dlm <= '0;  // upper byte of divisor
    end
    else begin
        if (we_lcr) lcr <= wdata_i;
        if (we_ier) ier <= {4'b0, wdata_i[3:0]};
        if (we_mcr) mcr <= {3'b0, wdata_i[4:0]};
        if (we_scr) scr <= wdata_i;
        if (we_dll) dll <= wdata_i;
        if (we_dlm) dlm <= wdata_i;
    end
end

// pulses //
assign thr_we_o = we_thr;
always @(posedge clk) if (we_thr) begin $write("%c", wdata_i); $fflush(); end   //sim: print tx
assign fcr_we_o = we_fcr;

assign wbyte_o = wdata_i;
assign rbr_pop_o = rd_en_i & (offset_i == 3'b0) & ~dlab;
assign lsr_rd_o = rd_en_i & (offset_i == 3'b101);
assign iir_rd_o = rd_en_i & (offset_i == 3'b010);

assign divisor_o = {dlm, dll};
assign lcr_frame_o = lcr[BYTE_WIDTH-2:0];
assign ier_o = ier[3:0];
assign loopback_o = mcr[4];

always_comb begin
    case(offset_i)
        3'b000: rdata_byte_o = dlab ? dll : rbr_i;
        3'b001: rdata_byte_o = dlab ? dlm : ier;
        3'b010: rdata_byte_o = iir_i;
        3'b011: rdata_byte_o = lcr;
        3'b100: rdata_byte_o = mcr;
        3'b101: rdata_byte_o = lsr_i;
        3'b110: rdata_byte_o = msr_i;
        3'b111: rdata_byte_o = scr;
        default: rdata_byte_o = '0;
    endcase
end
endmodule
