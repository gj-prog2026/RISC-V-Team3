module resultmux#(
    parameter WIDTH = 32
)(
    input logic [1:0] ResultSrc,
    input logic [WIDTH-1:0] ALUResult, LoadData, PCPlus4,
    output logic [WIDTH-1:0] result
);
always_comb begin
    case (ResultSrc)
        2'b00: result = ALUResult;
        2'b01: result = LoadData;
        2'b10: result = PCPlus4;
        default: result = '0;
    endcase
end
endmodule
