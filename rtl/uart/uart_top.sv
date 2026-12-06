module uart_top(
    input  logic        clk_i,
    input  logic        rst_i,

    input  logic        wr_en_i,
    input  logic        rd_en_i,
    input  logic [4:0]  addr_i,
    input  logic [31:0] wdata_i,
    
    input  logic        rx_i,

    output logic        irq_o,
    output logic        tx_o,
    output logic [31:0] rdata_o
);

// theoretically never turned on or used, but if hardware flow control is on
// accidentally, CTS = 0 would lead to being stuck in wait
// by making as if there is always a modem on and connected
logic [7:0]  msr;
assign msr = 8'b1011_0000;   // [7]: connected to other end; [5]: switched on; [4]: allow send

// from uart_rx but declared here first
logic [7:0]  rbr;

// from uart_status but declared here first
logic [7:0]  lsr;
logic [7:0]  iir;

logic        thr_we;
logic        fcr_we;
logic [7:0]  wbyte;
logic        rbr_pop;
logic        lsr_rd;
logic        iir_rd;

logic [15:0] divisor;    
logic [6:0]  lcr_frame;
logic [3:0]  ier;
logic        loopback;

logic [7:0]  rdata_byte;

uart_reg u_uart_reg(
    .clk            (clk_i),
    .rst            (rst_i),
    .rd_en_i        (rd_en_i),
    .wr_en_i        (wr_en_i),
    .offset_i       (addr_i[4:2]),
    .wdata_i        (wdata_i[7:0]),
    .rbr_i          (rbr),
    .iir_i          (iir),
    .lsr_i          (lsr),
    .msr_i          (msr),
    .thr_we_o       (thr_we),
    .fcr_we_o       (fcr_we),
    .wbyte_o        (wbyte),
    .rbr_pop_o      (rbr_pop),
    .lsr_rd_o       (lsr_rd),
    .iir_rd_o       (iir_rd),
    .divisor_o      (divisor),
    .lcr_frame_o    (lcr_frame),
    .ier_o          (ier),
    .loopback_o     (loopback),
    .rdata_byte_o   (rdata_byte)
);
assign rdata_o = {24'b0, rdata_byte};

logic tick;

uart_baud u_uart_baud(
    .clk            (clk_i),
    .rst            (rst_i),
    .divisor_i      (divisor),
    .tick_o         (tick)
);


logic    thre; 
logic    temt;
logic    tx;

uart_tx u_uart_tx(
    .clk            (clk_i),
    .rst            (rst_i),
    .tick_i         (tick),
    .thr_we_i       (thr_we),
    .wdata_i        (wbyte),
    .lcr_frame_i    (lcr_frame),
    .thre_o         (thre),
    .temt_o         (temt),
    .tx_o           (tx)
);

assign tx_o = tx;


logic        dr;
logic        oe;
logic        fe;
logic        bi;

uart_rx u_uart_rx(
    .clk            (clk_i),
    .rst            (rst_i),
    .tick_i         (tick),
    .rx_i           (rx_i),
    .loopback_i     (loopback),
    .tx_i           (tx),
    .rbr_pop_i      (rbr_pop),
    .lsr_rd_i       (lsr_rd),
    .rbr_o          (rbr),
    .dr_o           (dr),
    .oe_o           (oe),
    .fe_o           (fe),
    .bi_o           (bi)
);

uart_status u_uart_status(
    .clk            (clk_i),
    .rst            (rst_i),
    .dr_i           (dr),
    .oe_i           (oe),
    .fe_i           (fe),
    .bi_i           (bi),
    .thre_i         (thre),
    .temt_i         (temt),
    .ier_i          (ier),
    .iir_rd_i       (iir_rd),
    .thr_we_i       (thr_we),
    .lsr_o          (lsr),
    .iir_o          (iir),
    .irq_o          (irq_o)
);

endmodule
