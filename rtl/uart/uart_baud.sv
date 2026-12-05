// this module produces a tick every "divisor" number of cycles
module uart_baud(
    input  logic        clk,
    input  logic        rst,
    input  logic [15:0] divisor_i,

    output logic        tick_o
);

logic [15:0] cnt;

always_ff @(posedge clk) begin
    if(rst) begin
        cnt <= '0;
        tick_o <= 1'b0;
    end
    else begin
        tick_o <= 1'b0;
        cnt <= cnt + 16'd1;
        if(cnt >= divisor_i - 16'd1) begin   // >= not ==, so a smaller divisor written mid-count takes effect at once
            tick_o <= 1'b1; 
            cnt <= '0;
        end
    end
end

endmodule
