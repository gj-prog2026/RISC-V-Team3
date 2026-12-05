module plic #(
    parameter int unsigned UART_IRQ_ID = 1
)(
    input logic clk_i,
    input logic rst_i,

    // MMIO interface
    input logic wr_en_i,
    input logic rd_en_i,
    input logic [31:0] addr_i,
    input logic [31:0] wdata_i,

    // Interrupt source
    input logic uart_irq_i,

    // MMIO read data
    output logic [31:0] rdata_o,

    // Interrupt outputs
    output logic meip_o,
    output logic seip_o
);

// Register address map
localparam logic [31:0] ADDR_PRIORITY =UART_IRQ_ID * 32'd4;
localparam logic [31:0] ADDR_PENDING     = 32'h0000_1000;
localparam logic [31:0] ADDR_ENABLE_M    = 32'h0000_2000;
localparam logic [31:0] ADDR_ENABLE_S    = 32'h0000_2080;
localparam logic [31:0] ADDR_THRESHOLD_M = 32'h0020_0000;
localparam logic [31:0] ADDR_CLAIM_M     = 32'h0020_0004;
localparam logic [31:0] ADDR_THRESHOLD_S = 32'h0020_1000;
localparam logic [31:0] ADDR_CLAIM_S     = 32'h0020_1004;

// PLIC registers
logic [2:0] priority_uart;
logic enable_m;
logic enable_s;
logic [2:0] threshold_m;
logic [2:0] threshold_s;
logic pending;

// Interrupt gateway states
typedef enum logic [1:0] {
    IDLE,
    PENDING,
    IN_SERVICE
} state_e;

state_e curr_state, next_state;


// Register write logic
always_ff @(posedge clk_i) begin
    if (rst_i) begin
        priority_uart <= '0;
        enable_m <= 1'b0;
        enable_s <= 1'b0;
        threshold_m <= '0;
        threshold_s <= '0;
    end
    else if (wr_en_i) begin
        case (addr_i)
            ADDR_PRIORITY:
                priority_uart <= wdata_i[2:0];

            ADDR_ENABLE_M:
                enable_m <= wdata_i[UART_IRQ_ID];

            ADDR_ENABLE_S:
                enable_s <= wdata_i[UART_IRQ_ID];

            ADDR_THRESHOLD_M:
                threshold_m <= wdata_i[2:0];

            ADDR_THRESHOLD_S:
                threshold_s <= wdata_i[2:0];

            default: begin
            end
        endcase
    end
end


// Claim logic
// Threshold does not affect interrupt claims
logic claimable_m;
logic claimable_s;
logic claim_m;
logic claim_s;

assign claimable_m = pending & enable_m & (priority_uart != 3'd0);
assign claimable_s = pending & enable_s & (priority_uart != 3'd0);
assign claim_m = rd_en_i & (addr_i == ADDR_CLAIM_M) & claimable_m;
assign claim_s = rd_en_i & (addr_i == ADDR_CLAIM_S) & claimable_s;

// Complete logic
logic complete_m;
logic complete_s;

assign complete_m = wr_en_i & (addr_i == ADDR_CLAIM_M) & (wdata_i == UART_IRQ_ID) & enable_m;
assign complete_s = wr_en_i & (addr_i == ADDR_CLAIM_S) & (wdata_i == UART_IRQ_ID) & enable_s;

// Interrupt gateway FSM
// State transition
always_ff @(posedge clk_i) begin
    if (rst_i)
        curr_state <= IDLE;
    else
        curr_state <= next_state;
end

// Next state logic
always_comb begin
    next_state = curr_state;
    case (curr_state)
        IDLE:
            if (uart_irq_i)
                next_state = PENDING;

        PENDING:
            if (claim_m | claim_s)
                next_state = IN_SERVICE;

        IN_SERVICE:
            if (complete_m | complete_s)
                next_state = uart_irq_i
                           ? PENDING
                           : IDLE;

        default:
            next_state = IDLE;
    endcase
end
assign pending = (curr_state == PENDING);

// Interrupt notification logic
assign meip_o = claimable_m & (priority_uart > threshold_m);
assign seip_o = claimable_s & (priority_uart > threshold_s);


// MMIO read multiplexer
always_comb begin
    rdata_o = '0;
    case (addr_i)
        ADDR_PRIORITY:
            rdata_o[2:0] = priority_uart;

        ADDR_PENDING:
            rdata_o[UART_IRQ_ID] = pending;

        ADDR_ENABLE_M:
            rdata_o[UART_IRQ_ID] = enable_m;

        ADDR_ENABLE_S:
            rdata_o[UART_IRQ_ID] = enable_s;

        ADDR_THRESHOLD_M:
            rdata_o[2:0] = threshold_m;

        ADDR_THRESHOLD_S:
            rdata_o[2:0] = threshold_s;

        ADDR_CLAIM_M:
            rdata_o = claimable_m
                    ? UART_IRQ_ID : 32'd0;

        ADDR_CLAIM_S:
            rdata_o = claimable_s
                    ? UART_IRQ_ID : 32'd0;

        default:
            rdata_o = '0;
    endcase
end



endmodule
