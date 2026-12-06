//boot-linux copy: HAS_F/HAS_A parameters, fence.i (FENCE funct3 = 1) and the A extension are legal
module instruction_check #(
    parameter bit HAS_F = 1'b1,
    parameter bit HAS_A = 1'b1
)(
    input logic [31:0] Instr,
    input logic [2:0] frm,
    output logic IllegalInstruction
);
    logic [6:0] funct7;
    logic [2:0] funct3;
    logic [4:0] rs2;
    logic legal_rm;

    assign funct7 = Instr[31:25];
    assign funct3 = Instr[14:12];
    assign rs2 = Instr[24:20];
    assign legal_rm = (funct3 <= 3'd4) || (funct3 == 3'b111 && frm <= 3'd4);

    // Instruction encodings supported by the integer and floating-point datapaths
    always_comb begin
        case(Instr[6:0])
            7'h37, 7'h17, 7'h6F: IllegalInstruction = 1'b0;   // LUI, AUIPC, JAL
            7'h67: IllegalInstruction = (funct3 != 0);        // JALR
            7'h0F: IllegalInstruction = (funct3 > 1);         // FENCE, FENCE.I (Zifencei)
            7'h2F: IllegalInstruction = !HAS_A || (funct3 != 2);  // AMO, LR, SC (word only)
            7'h63: IllegalInstruction = (funct3 == 2 || funct3 == 3);
            7'h03: IllegalInstruction = !(funct3 == 3'd0 || funct3 == 3'd1 || funct3 == 3'd2 || funct3 == 3'd4 || funct3 == 3'd5);
            7'h23: IllegalInstruction = (funct3 > 2);
            7'h13: IllegalInstruction = (funct3 == 1 && funct7 != 0) ||
                (funct3 == 5 && funct7 != 0 && funct7 != 7'h20);
            7'h33: IllegalInstruction = !(funct7 == 0 || funct7 == 1 ||
                (funct7 == 7'h20 && (funct3 == 0 || funct3 == 5)));
            7'h73: IllegalInstruction = 1'b0;  // Checked by the SYSTEM decoder

            7'h07, 7'h27: IllegalInstruction = !HAS_F || (funct3 != 2);  // FLW, FSW
            7'h43, 7'h47, 7'h4B, 7'h4F:
                IllegalInstruction = !HAS_F || (Instr[26:25] != 0 || !legal_rm);
            7'h53: begin
                case(funct7)
                    7'h00, 7'h04, 7'h08, 7'h0C: IllegalInstruction = !legal_rm;
                    7'h2C: IllegalInstruction = (rs2 != 0 || !legal_rm); // FSQRT
                    7'h60, 7'h68: IllegalInstruction = (rs2 > 1 || !legal_rm); // FCVT
                    7'h10, 7'h50: IllegalInstruction = (funct3 > 2); // FSGNJ, compare
                    7'h14: IllegalInstruction = (funct3 > 1);        // FMIN, FMAX
                    7'h70: IllegalInstruction = (rs2 != 0 || funct3 > 1);
                    7'h78: IllegalInstruction = (rs2 != 0 || funct3 != 0);
                    default: IllegalInstruction = 1'b1;
                endcase
            end
            default: IllegalInstruction = 1'b1;
        endcase
        if (Instr[6:0] == 7'h53 && !HAS_F) IllegalInstruction = 1'b1;
    end
endmodule
