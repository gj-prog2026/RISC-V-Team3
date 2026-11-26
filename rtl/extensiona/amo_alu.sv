module amo_alu #(
    parameter WIDTH = 32
)(
    input logic [WIDTH-1:0] old_val, //read from memory
    input logic [WIDTH-1:0] rs2,
    input logic [4:0] funct5,
    output logic [WIDTH-1:0] new_val //value to write back
);

logic signed [WIDTH-1:0] old_s, rs2_s;
assign old_s = old_val;
assign rs2_s = rs2;

always_comb begin
    case (funct5)
    5'b00001: new_val = rs2;
    5'b00000: new_val = rs2 + old_val;
    5'b00100: new_val = old_val ^ rs2;
    5'b01100: new_val = old_val & rs2;
    5'b01000: new_val = old_val | rs2;
    5'b10000: new_val = (old_s < rs2_s) ? old_val : rs2; //amomin
    5'b10100: new_val = (old_s > rs2_s) ? old_val : rs2; //amomax
    5'b11000: new_val = (old_val < rs2) ? old_val : rs2; //minu
    5'b11100: new_val = (old_val > rs2) ? old_val : rs2; //maxu
    default: new_val = old_val;
    endcase
end
endmodule
