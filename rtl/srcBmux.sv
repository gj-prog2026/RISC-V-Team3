module srcBmux #(
    parameter WIDTH = 32
)(
    input  logic             ALUSrcB,
    input  logic [WIDTH-1:0] RD2, ImmExt,
    output logic [WIDTH-1:0] SrcB
);
assign SrcB = ALUSrcB ? ImmExt : RD2;   //0 = rs2 (R-type, branches), 1 = immediate
endmodule
