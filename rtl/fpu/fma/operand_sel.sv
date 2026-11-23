module operand_sel#(
    parameter DATA_WIDTH = 32
)(
    input logic [DATA_WIDTH-1:0] rs1,
    input logic [DATA_WIDTH-1:0] rs2,
    input logic [DATA_WIDTH-1:0] rs3,
    input logic [1:0] op_sel,
    output logic [DATA_WIDTH-1:0] a,
    output logic [DATA_WIDTH-1:0] b,
    output logic [DATA_WIDTH-1:0] c
);

always_comb begin
    case(op_sel)
    // fused instructions: a*b +/- c
        2'b00: begin
            a = rs1;
            b = rs2;
            c = rs3;
        end
    // add/sub: a*1.0 +/- c
    // so b = 1.0 which is a floating pt 1
    // use the formula: 1.m * 2^(exp-127) as it is a normal num
    // b is positive so it's 0|011_1111_1|000_0000_0000_0000_0000_0000
        2'b01: begin
            a = rs1;
            b = 32'h3f800000;
            c = rs2;
        end
    // mul: a*b - 0
    // use -0 (conventional) so bit 31 = 1
        2'b10: begin
            a = rs1;
            b = rs2;
            c = 32'h80000000;
        end
        default: begin
            a = rs1;
            b = rs2;
            c = rs3;
        end
    endcase
end

endmodule
