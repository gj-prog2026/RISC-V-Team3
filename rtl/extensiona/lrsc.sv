module lrsc(
    input logic clk, rst, stall,
    input logic lr, sc, we,
    input logic [31:0] addr,
    output logic sc_pass
);
    logic valid;
    logic [31:2] lr_addr;

    assign sc_pass = valid && (addr[31:2] == lr_addr[31:2]); // valid and same word

    always_ff @(posedge clk) begin
        if (rst) valid <= 0;
        else if (!stall) begin
            if (lr) begin
                 // save addr, set valid
                valid <= 1'b1;
                lr_addr <= addr[31:2];
            end
            else if (sc)
                valid <= 0;
            else if (we && lr_addr[31:2] == addr[31:2])
                valid <= 0;
        end
    end
endmodule
