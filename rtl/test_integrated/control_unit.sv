module control_unit(
    input logic [31:0] instrc,
    input logic [6:0] op,
    input logic [2:0] funct3,
    input logic funct7_5,

    output logic RegWrite,
    output logic [1:0] ResultSrc,
    output logic MemWrite,
    output logic Jump,
    output logic Branch,
    output logic Jalr,
    output logic [3:0] ALUCtrl,
    output logic [1:0] ALUSrcA,
    output logic ALUSrcB,
    output logic [2:0] ImmSrc,


    output logic IsSystem,

    // CSR signal
    output logic CSRValid,
    output logic [11:0] CSRAddr,
    output logic [1:0] CSROp,
    output logic CSRImm,
    output logic CSRReadReq,
    output logic CSRWriteReq,
    output logic CSRRegWrite,

    // Privileged instructions
    output logic ECALL,
    output logic EBREAK,
    output logic MRET,
    output logic SRET,
    output logic WFI,
    output logic SFENCE_VMA,

    // Hazard control
    output logic SystemUsesRs1,
    output logic SystemUsesRs2,

    // Exception
    output logic IllegalSystem
);



system_decoder sys_dec (
    .instr(instrc),
    .IsSystem(IsSystem),
    .CSRValid(CSRValid),
    .CSRAddr(CSRAddr),
    .CSROp(CSROp),
    .CSRImm(CSRImm),
    .CSRReadReq(CSRReadReq),
    .CSRWriteReq(CSRWriteReq),
    .CSRRegWrite(CSRRegWrite),
    .ECALL(ECALL),
    .EBREAK(EBREAK),
    .MRET(MRET),
    .SRET(SRET),
    .WFI(WFI),
    .SFENCE_VMA(SFENCE_VMA),
    .UsesRs1(SystemUsesRs1),
    .UsesRs2(SystemUsesRs2),
    .IllegalSystem(IllegalSystem)
);




always_comb begin
    RegWrite = 1'b0;
    ResultSrc = 2'b0;
    MemWrite = 1'b0;
    Jump = 1'b0;
    Branch = 1'b0;
    Jalr = 1'b0;
    ALUCtrl = 4'b0000;
    ALUSrcA = 2'b00;
    ALUSrcB = 1'b0; 
    ImmSrc = 3'b000;

    if(op == 7'b0110011)begin
        // R_type instructions, all change register
        RegWrite = 1'b1;
        case(funct3)
            3'b000: begin
                // add
                if(funct7_5 == 1'b0) ALUCtrl = 4'b0000;
                // sub
                else ALUCtrl = 4'b0001;
            end
            // sll
            3'b001: ALUCtrl = 4'b0111;
            // slt
            3'b010: ALUCtrl = 4'b0101;
            // sltu
            3'b011: ALUCtrl = 4'b0110;
            // xor
            3'b100: ALUCtrl = 4'b0100;
            3'b101: begin
                // srl
                if(funct7_5 == 1'b0) ALUCtrl = 4'b1000;
                // sra
                else ALUCtrl = 4'b1001;
            end
            //or
            3'b110: ALUCtrl = 4'b0011;
            //and 
            3'b111: ALUCtrl = 4'b0010;
            default: begin
                
            end
        endcase
    end
    // I-type instruction
    else if(op == 7'b0010011) begin
        // did not specify ImmSrc here
        // as it is 000 the defaults
        RegWrite = 1'b1;
        ALUSrcB = 1'b1; 
        case(funct3)
            // addi
            3'b000: ALUCtrl = 4'b0000;
            // slli
            3'b001: ALUCtrl = 4'b0111;
            // slti
            3'b010: ALUCtrl = 4'b0101;
            // sltiu
            3'b011: ALUCtrl = 4'b0110;
            // xori
            3'b100: ALUCtrl = 4'b0100;
            3'b101: begin
                // srli
                if(funct7_5 == 1'b0) ALUCtrl = 4'b1000;
                // srai
                else ALUCtrl = 4'b1001;
            end
            //ori
            3'b110: ALUCtrl = 4'b0011;
            //andi
            3'b111: ALUCtrl = 4'b0010;
        endcase
    end
    // L-type instruction (encoded into I-type format)
    else if(op == 7'b0000011) begin
        // all load instr do rs1 + offset
        // so ALU_Ctrl_D = 4'b0000 which is the defaults
        RegWrite = 1'b1;
        ALUSrcB = 1'b1; 
        ResultSrc = 2'b01;
    end
    // S-type instruction (store)
    else if(op == 7'b0100011) begin
        // all store instr copy rs2 value into mem address
        ALUSrcB = 1'b1;
        MemWrite = 1'b1;
        ImmSrc = 3'b001;
    end
    // B-type instruction (branch)
    // compare two registers' values and jump to the offset if true
    else if(op == 7'b1100011) begin
        Branch = 1'b1;
        // comparison is done by subtraction
        ALUCtrl = 4'b0001;
        ImmSrc = 3'b010;
    end
    // J-type instruction
    // jal
    else if(op == 7'b1101111) begin 
        Jump = 1'b1;
        ImmSrc = 3'b011;
        ResultSrc = 2'b10;
        RegWrite = 1'b1;
    end
    // jalr
    // add 12-bit signed imm to rs1 (and set LSB 0 but not task of control unit)
    else if(op == 7'b1100111) begin 
        // I-immediate so ImmSrc = 3'b000 the default
        Jalr = 1'b1;
        ResultSrc = 2'b10;
        RegWrite = 1'b1;
        ALUSrcB = 1'b1;
    end

    // U-type instruction
    // lui 
    // build 32-bit constants and write it to rd
    else if(op == 7'b0110111) begin
        ImmSrc = 3'b100;
        RegWrite = 1'b1;
        // the imm value must go through the alu adder
        // do need the following signals to make sure imm is not changed
        ALUSrcA = 2'b10;
        ALUSrcB = 1'b1;
    end
    // auipc
    // add the 32-bit imm offset to the PC and stored in rd as well
    else if(op == 7'b0010111) begin
        ImmSrc = 3'b100;
        RegWrite = 1'b1;
        ALUSrcA = 2'b01;
        ALUSrcB = 1'b1;
    end
    // SYSTEM instructions
    else if(op == 7'b1110011) begin
        if(CSRValid) begin
            RegWrite = CSRRegWrite;
            ResultSrc = 2'b00;  // The M/W result carries the old CSR value
        end
    end
    
end

endmodule
