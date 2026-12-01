module pc_counter #(
    parameter RESET_PC = 32'hBFC0_0000
)(
    input  logic        clk,
    input  logic        rst,
    input  logic        Enable,      //1 = update (this is ~Stall_F)
    input  logic [31:0] PcNext,      //chosen in ifu: redirect target or predicted next PC
    output logic [31:0] PC_out
);
    logic [31:0] pc_reg;

    always_ff @(posedge clk) begin
        if (rst)         pc_reg <= RESET_PC;
        else if (Enable) pc_reg <= PcNext;
    end

    assign PC_out = pc_reg;
endmodule
