module control_unit #(
    parameter INSTR_WIDTH = 32
)(
    input logic [6:0] op,
    input logic [2:0] funct3,
    input logic funct7_5,
    output logic RegWrite_D,
    output logic [1:0] ResultSrc_D,
    output logic MemWrite_D,
    output logic [2:0] funct3_D,
    output logic Jump_D,
    output logic Branch_D,
    output logic Jalr_D,
    output logic [3:0] ALUCtrl_D,
    output logic ALUSrcB_D,
    output logic [1:0] ALUSrcA_D,
    output logic [2:0] ImmSrc_D
);

always_comb begin
    RegWrite_D = 1'b0;
    ResultSrc_D = 2'b0;
    MemWrite_D = 1'b0;
    funct3_D = funct3;
    Jump_D = 1'b0;
    Branch_D = 1'b0;
    Jalr_D = 1'b0;
    ALUCtrl_D = 4'b0000;
    ALUSrcA_D = 2'b00;
    ALUSrcB_D = 1'b0; 
    ImmSrc_D = 3'b000;

    if(op == 7'b0110011)begin
        // R_type instructions, all change register
        RegWrite_D = 1'b1;
        case(funct3)
            3'b000: begin
                // add
                if(funct7_5 == 1'b0) ALUCtrl_D = 4'b0000;
                // sub
                else ALUCtrl_D = 4'b0001;
            end
            // sll
            3'b001: ALUCtrl_D = 4'b0111;
            // slt
            3'b010: ALUCtrl_D = 4'b0101;
            // sltu
            3'b011: ALUCtrl_D = 4'b0110;
            // xor
            3'b100: ALUCtrl_D = 4'b0100;
            3'b101: begin
                // srl
                if(funct7_5 == 1'b0) ALUCtrl_D = 4'b1000;
                // sra
                else ALUCtrl_D = 4'b1001;
            end
            //or
            3'b110: ALUCtrl_D = 4'b0011;
            //and 
            3'b111: ALUCtrl_D = 4'b0010;
            default: begin
                
            end
        endcase
    end
    // I-type instruction
    else if(op == 7'b0010011) begin
        // did not specify ImmSrc here
        // as it is 000 the defaults
        RegWrite_D = 1'b1;
        ALUSrcB_D = 1'b1; 
        case(funct3)
            // addi
            3'b000: ALUCtrl_D = 4'b0000;
            // slli
            3'b001: ALUCtrl_D = 4'b0111;
            // slti
            3'b010: ALUCtrl_D = 4'b0101;
            // sltiu
            3'b011: ALUCtrl_D = 4'b0110;
            // xori
            3'b100: ALUCtrl_D = 4'b0100;
            3'b101: begin
                // srli
                if(funct7_5 == 1'b0) ALUCtrl_D = 4'b1000;
                // srai
                else ALUCtrl_D = 4'b1001;
            end
            //ori
            3'b110: ALUCtrl_D = 4'b0011;
            //andi
            3'b111: ALUCtrl_D = 4'b0010;
        endcase
    end
    // L-type instruction (encoded into I-type format)
    else if(op == 7'b0000011) begin
        // all load instr do rs1 + offset
        // so ALU_Ctrl_D = 4'b0000 which is the defaults
        RegWrite_D = 1'b1;
        ALUSrcB_D = 1'b1; 
        ResultSrc_D = 2'b01;
    end
    // S-type instruction (store)
    else if(op == 7'b0100011) begin
        // all store instr copy rs2 value into mem address
        ALUSrcB_D = 1'b1;
        MemWrite_D = 1'b1;
        ImmSrc_D = 3'b001;
    end
    // B-type instruction (branch)
    // compare two registers' values and jump to the offset if true
    else if(op == 7'b1100011) begin
        Branch_D = 1'b1;
        // comparison is done by subtraction
        ALUCtrl_D = 4'b0001;
        ImmSrc_D = 3'b010;
    end
    // J-type instruction
    // jal
    else if(op == 7'b1101111) begin 
        Jump_D = 1'b1;
        ImmSrc_D = 3'b011;
        ResultSrc_D = 2'b10;
        RegWrite_D = 1'b1;
    end
    // jalr
    // add 12-bit signed imm to rs1 (and set LSB 0 but not task of control unit)
    else if(op == 7'b1100111) begin 
        // I-immediate so ImmSrc = 3'b000 the default
        Jalr_D = 1'b1;
        ResultSrc_D = 2'b10;
        RegWrite_D = 1'b1;
        ALUSrcB_D = 1'b1;
    end

    // U-type instruction
    // lui 
    // build 32-bit constants and write it to rd
    else if(op == 7'b0110111) begin
        ImmSrc_D = 3'b100;
        RegWrite_D = 1'b1;
        // the imm value must go through the alu adder
        // do need the following signals to make sure imm is not changed
        ALUSrcA_D = 2'b10;
        ALUSrcB_D = 1'b1;
    end
    // auipc
    // add the 32-bit imm offset to the PC and stored in rd as well
    else if(op == 7'b0010111) begin
        ImmSrc_D = 3'b100;
        RegWrite_D = 1'b1;
        ALUSrcA_D = 2'b01;
        ALUSrcB_D = 1'b1;
    end
    // system instr
    // fence, ecalls and ebreaks are handled as NOP at this stage
    // because they are only useful for memory ordering
    // and we haven't done trap support yet
    
end

endmodule
