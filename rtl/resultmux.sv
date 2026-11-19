module resultmux#(
    parameter WIDTH = 32
)(
    input logic [2:0] resultsrc,
    input logic [WIDTH-1:0] aluresult, readdata, pcplus4, immext, pctarget,
    output logic [WIDTH-1:0] result
);
always_comb begin
    case (resultsrc)
        3'b000: result = aluresult;
        3'b001: result = readdata;
        3'b010: result = pcplus4;
        3'b011: result = immext;
        3'b100: result = pctarget;
        default: result = '0;
    endcase
end
endmodule
