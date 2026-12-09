//cpu with uart0_rx tied to uart0_tx, uart1_rx tied to uart1_tx so tests/asm/uart.s can read back what it sends
//uart.s sets the divisor to 1 (16 cycles a bit) to keep the test short, and every byte sent is printed
module top_uart_loop #(
    parameter int DATA_CACHE = 1,
    parameter int CLKS_PER_BIT = 16
)(
    input  logic        clk,
    input  logic        rst,
    input  logic        trigger,
    output logic [31:0] a0
);
    logic tx0;
    logic tx1;
    logic line;
    assign line = tx0 & tx1;      //wired-AND: idle high, either UART can pull it low

    top #(.DATA_CACHE(DATA_CACHE)) cpu (
        .clk(clk), .rst(rst), .trigger(trigger), .a0(a0),
        .uart0_tx(tx0), .uart0_rx(tx0), .uart1_tx(tx1), .uart1_rx(tx1),
        .DRAM_CKE(), .DRAM_CS_N(), .DRAM_RAS_N(), .DRAM_CAS_N(), .DRAM_WE_N(),
        .DRAM_BA(), .DRAM_ADDR(), .DRAM_DQM(), .DRAM_DQ_OUT(), .DRAM_DQ_OE(), .DRAM_DQ_IN(16'd0)
    );

    //decode tx like a terminal would and print each byte
    logic       active;
    int         wait_cnt, bitn;
    logic [7:0] ch;
    always_ff @(posedge clk) begin
        if (rst) begin
            active <= 1'b0;
        end else if (!active) begin
            if (!line) begin                                  //start bit
                active   <= 1'b1;
                wait_cnt <= CLKS_PER_BIT + CLKS_PER_BIT/2 - 1;  //to the middle of bit 0
                bitn     <= 0;
            end
        end else if (wait_cnt == 0) begin
            if (bitn < 8) begin
                ch       <= {(line), ch[7:1]};
                bitn     <= bitn + 1;
                wait_cnt <= CLKS_PER_BIT - 1;
            end else begin                                  //middle of the stop bit
                active <= 1'b0;
                $write("[uart] 0x%02h %s\n", ch, (ch >= 8'h20 && ch < 8'h7f) ? string'(ch) : "");
            end
        end else begin
            wait_cnt <= wait_cnt - 1;
        end
    end
endmodule
