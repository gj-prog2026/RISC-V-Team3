module board_b_uart #(
    parameter logic [31:0] UART0_BASE = 32'h1000_0000,
    parameter logic [31:0] UART1_BASE = 32'h1000_1000
)(
    input logic clk,
    input logic rst,
    input  logic        MMIO_valid,
    input  logic        MMIO_we,
    input  logic [1:0]  MMIO_size,
    input  logic [31:0] MMIO_addr,
    input  logic [31:0] MMIO_wdata,
    output logic [31:0] MMIO_rdata,
    output logic        MMIO_ready,
    output logic        MMIO_error,
    output logic        UART_hit,

    // UART0: Linux console
    input  logic        console_rx,
    output logic        console_tx,
    output logic        uart0_irq,

    // UART1: Board B to Board C
    input  logic        link_rx,
    output logic        link_tx,
    output logic        uart1_irq
);
    logic        uart0_valid;
    logic        uart0_ready;
    logic        uart0_error;
    logic        uart0_fire;
    logic [31:0] uart0_addr;
    logic [31:0] uart0_rdata;

    logic        uart1_valid;
    logic        uart1_ready;
    logic        uart1_error;
    logic        uart1_fire;
    logic [31:0] uart1_addr;
    logic [31:0] uart1_rdata;


    // UART address decoder
    uart_mmio_decode #(
        .UART0_BASE (UART0_BASE),
        .UART1_BASE (UART1_BASE)
    ) u_decode (
        .MMIO_valid (MMIO_valid),
        .MMIO_addr  (MMIO_addr),
        .MMIO_rdata (MMIO_rdata),
        .MMIO_ready (MMIO_ready),
        .MMIO_error (MMIO_error),
        .UART_hit   (UART_hit),
        .UART0_valid (uart0_valid),
        .UART0_addr  (uart0_addr),
        .UART0_rdata (uart0_rdata),
        .UART0_ready (uart0_ready),
        .UART0_error (uart0_error),
        .UART1_valid (uart1_valid),
        .UART1_addr  (uart1_addr),
        .UART1_rdata (uart1_rdata),
        .UART1_ready (uart1_ready),
        .UART1_error (uart1_error)
    );

    function automatic logic access_ok(
        input logic [31:0] offset,
        input logic [1:0]  size
    );
        access_ok = (size == 2'b10) && (offset[1:0] == 2'b00) && (offset < 32'h20);
    endfunction


    // UART MMIO control
    assign uart0_ready = uart0_valid && !rst;
    assign uart0_error = uart0_ready && !access_ok(uart0_addr, MMIO_size);
    assign uart0_fire = uart0_ready && !uart0_error;

    assign uart1_ready = uart1_valid && !rst;
    assign uart1_error = uart1_ready && !access_ok(uart1_addr, MMIO_size);
    assign uart1_fire = uart1_ready && !uart1_error;



    // UART0
    uart_top u_console (
        .clk_i   (clk),
        .rst_i   (rst),
        .wr_en_i (uart0_fire &&  MMIO_we),
        .rd_en_i (uart0_fire && !MMIO_we),
        .addr_i  (uart0_addr[4:0]),
        .wdata_i (MMIO_wdata),
        .rdata_o (uart0_rdata),
        .rx_i    (console_rx),
        .tx_o    (console_tx),
        .irq_o   (uart0_irq)
    );

    // UART1
    uart_top u_link (
        .clk_i   (clk),
        .rst_i   (rst),
        .wr_en_i (uart1_fire &&  MMIO_we),
        .rd_en_i (uart1_fire && !MMIO_we),
        .addr_i  (uart1_addr[4:0]),
        .wdata_i (MMIO_wdata),
        .rdata_o (uart1_rdata),
        .rx_i    (link_rx),
        .tx_o    (link_tx),
        .irq_o   (uart1_irq)
    );

endmodule
