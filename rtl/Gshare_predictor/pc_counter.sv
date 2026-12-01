// NOT USED: old copy kept for reference. The CPU uses rtl/pc_counter.sv instead (see README.md in this folder).
module Pc_counter(
    input logic clk,
    input logic rst,
    input logic Enable,
    input logic [31:0] PcNext,
    output logic [31:0] PC_out
);

    logic [31:0] pc_reg;

    always_ff @(posedge clk) begin
        if (rst)
            pc_reg <= 32'hBFC0_0000;

        else if (Enable)
            pc_reg <= PcNext;
    end

    assign PC_out = pc_reg;

endmodule
