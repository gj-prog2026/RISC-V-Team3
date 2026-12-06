module uart_mmio_decode #(
    parameter logic [31:0] UART0_BASE = 32'h1000_0000,
    parameter logic [31:0] UART1_BASE = 32'h1000_1000
)(
    // CPU MMIO interface
    input  logic        MMIO_valid,
    input  logic [31:0] MMIO_addr,

    output logic [31:0] MMIO_rdata,
    output logic        MMIO_ready,
    output logic        MMIO_error,

    // UART 0 interface
    output logic        UART0_valid,
    output logic [31:0] UART0_addr,

    input  logic [31:0] UART0_rdata,
    input  logic        UART0_ready,
    input  logic        UART0_error,

    // UART 1 interface
    output logic        UART1_valid,
    output logic [31:0] UART1_addr,

    input  logic [31:0] UART1_rdata,
    input  logic        UART1_ready,
    input  logic        UART1_error,

    // Address belongs to either UART
    output logic        UART_hit
);

    logic UART0_sel;
    logic UART1_sel;


    // Address decoding
    assign UART0_sel =
        (MMIO_addr[31:12] == UART0_BASE[31:12]);

    assign UART1_sel =
        (MMIO_addr[31:12] == UART1_BASE[31:12]);


    // Peripheral selection
    assign UART0_valid = MMIO_valid && UART0_sel;

    assign UART1_valid = MMIO_valid && UART1_sel;

    assign UART_hit = UART0_sel || UART1_sel;


    // Convert full addresses into local addresses
    assign UART0_addr = MMIO_addr - UART0_BASE;

    assign UART1_addr = MMIO_addr - UART1_BASE;


    // MMIO response multiplexer
    always_comb begin
        MMIO_rdata = 32'b0;
        MMIO_ready = 1'b0;
        MMIO_error = 1'b0;

        if (UART0_valid) begin
            MMIO_rdata = UART0_rdata;
            MMIO_ready = UART0_ready;
            MMIO_error = UART0_error;
        end
        else if (UART1_valid) begin
            MMIO_rdata = UART1_rdata;
            MMIO_ready = UART1_ready;
            MMIO_error = UART1_error;
        end
    end

endmodule
