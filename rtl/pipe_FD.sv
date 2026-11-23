//Fetch to Decode pipeline register
module pipe_FD #(
    parameter WIDTH = 32
)(
    input  logic             clk,
    input  logic             rst,
    input  logic             en,        //0 = hold (stall)
    input  logic             clr,       //1 = clear to no operation

    input  logic [WIDTH-1:0] Instr_F,
    input  logic [WIDTH-1:0] PC_F,
    input  logic [WIDTH-1:0] PCPlus4_F,

    output logic [WIDTH-1:0] Instr_D,
    output logic [WIDTH-1:0] PC_D,
    output logic [WIDTH-1:0] PCPlus4_D
);

always_ff @(posedge clk) begin
    if (rst || clr) begin
        Instr_D   <= '0;
        PC_D      <= '0;
        PCPlus4_D <= '0;
    end
    else if (en) begin
        Instr_D   <= Instr_F;
        PC_D      <= PC_F;
        PCPlus4_D <= PCPlus4_F;
    end
end

endmodule
