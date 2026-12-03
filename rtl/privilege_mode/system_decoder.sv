module system_decoder (
    input logic [31:0] instr,

    output logic IsSystem,

    // CSR control
    output logic CSRValid,
    output logic [11:0] CSRAddr,
    output logic [1:0] CSROp,
    output logic CSRImm,
    output logic CSRReadReq,
    output logic CSRWriteReq,
    output logic CSRRegWrite,

    // System instructions
    output logic ECALL,
    output logic EBREAK,
    output logic MRET,
    output logic SRET,
    output logic WFI,
    output logic SFENCE_VMA,

    // Hazard control
    output logic UsesRs1,
    output logic UsesRs2,

    // Illegal instruction
    output logic IllegalSystem
);

    // CSR operations
    localparam logic [1:0] CSR_NONE  = 2'b00;
    localparam logic [1:0] CSR_WRITE = 2'b01;
    localparam logic [1:0] CSR_SET   = 2'b10;
    localparam logic [1:0] CSR_CLEAR = 2'b11;

    // SYSTEM opcode
    localparam logic [6:0] OPCODE_SYSTEM = 7'b1110011;

    // Instruction fields
    logic [6:0] opcode;
    logic [2:0] funct3;

    logic [4:0] rs1;
    logic [4:0] rs2;
    logic [4:0] rd;

    assign opcode = instr[6:0];
    assign funct3 = instr[14:12];

    assign rs1 = instr[19:15];
    assign rs2 = instr[24:20];
    assign rd  = instr[11:7];

    assign CSRAddr = instr[31:20];

    assign IsSystem = (opcode == OPCODE_SYSTEM);

    always_comb begin
        // Default control signal
        CSRValid    = 1'b0;
        CSROp       = CSR_NONE;
        CSRImm      = 1'b0;
        CSRReadReq  = 1'b0;
        CSRWriteReq = 1'b0;
        CSRRegWrite = 1'b0;

        ECALL       = 1'b0;
        EBREAK      = 1'b0;
        MRET        = 1'b0;
        SRET        = 1'b0;
        WFI         = 1'b0;
        SFENCE_VMA  = 1'b0;

        UsesRs1     = 1'b0;
        UsesRs2     = 1'b0;
        IllegalSystem = 1'b0;

        if (IsSystem) begin
            case (funct3)
                // Special SYSTEM instructions
                3'b000: begin
                    case (instr)
                        32'h00000073: ECALL  = 1'b1;
                        32'h00100073: EBREAK = 1'b1;
                        32'h30200073: MRET   = 1'b1;
                        32'h10200073: SRET   = 1'b1;
                        32'h10500073: WFI    = 1'b1;

                        default: begin
                            // SFENCE.VMA
                            if ((instr[31:25] == 7'b0001001) &&
                                (rd == 5'b00000)) begin

                                SFENCE_VMA = 1'b1;

                                UsesRs1 = (rs1 != 5'b0);
                                UsesRs2 = (rs2 != 5'b0);

                            end
                            else begin
                                IllegalSystem = 1'b1;
                            end
                        end
                    endcase
                end

                // CSRRW, CSRRS, CSRRC, CSRRWI, CSRRSI, CSRRCI
                3'b001, 3'b010, 3'b011, 3'b101, 3'b110, 3'b111: begin
                    CSRValid = 1'b1;
                    CSRImm = funct3[2];

                    case (funct3[1:0])
                        2'b01: CSROp = CSR_WRITE;
                        2'b10: CSROp = CSR_SET;
                        2'b11: CSROp = CSR_CLEAR;
                        default: CSROp = CSR_NONE;
                    endcase

                    // CSR read/write conditions
                    if (CSROp == CSR_WRITE) begin
                        CSRReadReq  = (rd != 5'b0);
                        CSRWriteReq = 1'b1;
                    end
                    else begin
                        CSRReadReq  = 1'b1;
                        CSRWriteReq = (rs1 != 5'b0);
                    end

                    // Integer register writeback
                    CSRRegWrite = (rd != 5'b0);

                    // Register operand dependency
                    UsesRs1 = !CSRImm && (rs1 != 5'b0);
                end

                // Unsupported SYSTEM encoding
                default: begin
                    IllegalSystem = 1'b1;
                end
            endcase
        end
    end
endmodule
