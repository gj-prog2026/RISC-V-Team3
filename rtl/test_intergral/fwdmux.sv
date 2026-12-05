//Forwarding mux in front of the ALU source mux
module fwdmux #(
    parameter WIDTH = 32
)(
    input  logic [1:0]       Forward,
    input  logic [WIDTH-1:0] RD_E,          //value read from register file in Decode
    input  logic [WIDTH-1:0] Result_W,      //value being written back right now
    input  logic [WIDTH-1:0] ALUResult_M,   //ALU result one stage ahead
    output logic [WIDTH-1:0] Out
);
always_comb begin
    case (Forward)
        2'b00:   Out = RD_E;
        2'b01:   Out = Result_W;
        2'b10:   Out = ALUResult_M;
        default: Out = RD_E;
    endcase
end
endmodule
