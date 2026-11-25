module pc_mux #(
    parameter WIDTH = 32
)(
    input logic [1:0] pcsrc,
    input logic [WIDTH-1:0] pcplus4, pctarget, aluresult,
    output logic [WIDTH-1:0] pcnext
);
always_comb begin
    case (pcsrc)
        2'b00: pcnext = pcplus4;
        2'b01: pcnext = pctarget;
        2'b10: pcnext = {aluresult[WIDTH-1:1],1'b0};
        default: pcnext = pcplus4;
    endcase
end

endmodule