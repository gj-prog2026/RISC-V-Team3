module alu #(
    parameter WIDTH = 32
)(
    input  logic [WIDTH-1:0] ALUop1, ALUop2,
    input  logic [3:0]       ALUctrl,           //1 bit becomes 4 bits
    output logic [WIDTH-1:0] ALUout,
    output logic             Z, //zero
    output logic             N, //negative
    output logic             C, //carry
    output logic             V  //overflow
);
    logic [WIDTH-1:0]        InvALUop2;
    logic [WIDTH:0]          sum;
    
    assign InvALUop2 = ALUctrl[0] ? ~ALUop2:ALUop2;
    assign sum = {1'b0, ALUop1} + {1'b0, InvALUop2} + {{WIDTH{1'b0}}, ALUctrl[0]};  //concatenation just to make the inputs match the number of bits in sum

    always_comb begin
        case (ALUctrl)
            4'b0000:    ALUout = sum[WIDTH-1:0];           // addi
            4'b0001:    ALUout = sum[WIDTH-1:0];           // subtract
            4'b0010:    ALUout = ALUop1 & ALUop2;           // andi
            4'b0011:    ALUout = ALUop1 | ALUop2;           // ori
            4'b0100:    ALUout = ALUop1 ^ ALUop2;           // xori
            4'b0101:    ALUout = {31 'b0, $signed(ALUop1) < $signed(ALUop2)};     // slt(set less than)
            4'b0110:    ALUout = {31 'b0, ALUop1 < ALUop2};     // sltu (unsigned)
            4'b0111:    ALUout = ALUop1 << ALUop2[4:0];     // sll (logical shift left)
            4'b1000:    ALUout = ALUop1 >> ALUop2[4:0];     // srl (logical shift right)
            4'b1001:    ALUout = $signed(ALUop1) >>> ALUop2[4:0];     // sra (arithmetic shift right)
            default: ALUout = '0;
        endcase
    end

    assign Z = (ALUout == '0);
    assign N = (ALUout[WIDTH-1]);  //1 if negative, 0 if positive
    assign C = sum[WIDTH];        //takes MSB of sum
    assign V = (~(ALUctrl[0] ^ ALUop1[WIDTH-1] ^ ALUop2[WIDTH-1])) & (ALUop1[WIDTH-1] ^ sum[WIDTH-1]);
endmodule
