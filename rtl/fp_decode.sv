//Decodes the RV32F instructions (and the CSR instructions used for fflags/frm/fcsr)
//in the Decode stage. It runs next to control_unit:
//  - flw/fsw are passed to control_unit as lw/sw (CtrlOp), so they reuse the normal
//    address calculation and memory path. Only the register file they use is different.
//  - everything else here is ignored by control_unit (it gives all-zero controls for these
//    opcodes), so these signals are the only control for them.
module fp_decode
import fpu_pkg::*;
(
    input  logic [31:0] Instr,

    output logic [6:0]  CtrlOp,       //opcode given to control_unit and the hazard unit (flw -> lw, fsw -> sw)

    output logic        FpuOp,        //instruction runs on the FPU
    output fpu_op       FpuFunc,      //which FPU operation (fpu_pkg)
    output logic        FpuMod,       //op_mod: sub/msub/nmadd, unsigned for conversions
    output logic        FpuIntA,      //FPU operand 0 comes from the integer regfile (fcvt.s.w/wu)

    output logic        FRegWrite,    //writes an f register
    output logic        IntWrite,     //FP-family instruction that writes an x register (feq/flt/fle, fclass, fcvt.w.s, fmv.x.w, CSR)
    output logic        FLoad,        //flw: stop control_unit's integer RegWrite
    output logic        FStore,       //fsw: store data comes from the FP regfile

    output logic        FMvXW,        //fmv.x.w: x[rd] = f[rs1] bits
    output logic        FMvWX,        //fmv.w.x: f[rd] = x[rs1] bits
    output logic        CsrOp,        //csrrw/csrrs/csrrc(i)

    output logic        FUsesRs1,     //reads f[rs1]
    output logic        FUsesRs2,     //reads f[rs2]
    output logic        FUsesRs3,     //reads f[rs3] (fused multiply-add)
    output logic        IntUsesRs1    //FP-family instruction that reads x[rs1] (for the load-use check)
);

    logic [6:0] op;
    logic [6:0] funct7;
    logic [2:0] funct3;
    logic [4:0] rs2;
    logic [1:0] fmt;

    assign op     = Instr[6:0];
    assign funct7 = Instr[31:25];
    assign funct3 = Instr[14:12];
    assign rs2    = Instr[24:20];
    assign fmt    = Instr[26:25];       

    always_comb begin
        CtrlOp     = op;
        FpuOp      = 1'b0;
        FpuFunc    = ADD;
        FpuMod     = 1'b0;
        FpuIntA    = 1'b0;
        FRegWrite  = 1'b0;
        IntWrite   = 1'b0;
        FLoad      = 1'b0;
        FStore     = 1'b0;
        FMvXW      = 1'b0;
        FMvWX      = 1'b0;
        CsrOp      = 1'b0;
        FUsesRs1   = 1'b0;
        FUsesRs2   = 1'b0;
        FUsesRs3   = 1'b0;
        IntUsesRs1 = 1'b0;

        case (op)
            //flw: behaves like lw, but the result goes to an f register
            7'b0000111: if (funct3 == 3'b010) begin
                CtrlOp    = 7'b0000011;
                FLoad     = 1'b1;
                FRegWrite = 1'b1;
            end

            //fsw: behaves like sw, but the store data is f[rs2]
            7'b0100111: if (funct3 == 3'b010) begin
                CtrlOp   = 7'b0100011;
                FStore   = 1'b1;
                FUsesRs2 = 1'b1;
            end

            //fused multiply-add: fmadd, fmsub, fnmsub, fnmadd (rs3 = Instr[31:27])
            7'b1000011, 7'b1000111, 7'b1001011, 7'b1001111: if (fmt == 2'b00) begin
                FpuOp     = 1'b1;
                FRegWrite = 1'b1;
                FUsesRs1  = 1'b1;
                FUsesRs2  = 1'b1;
                FUsesRs3  = 1'b1;
                FpuFunc   = op[3] ? FNMSUB : FMADD;   //10x1011 / 10x1111 are the negated forms
                FpuMod    = op[2];                    //fmsub / fnmadd
            end

            //OP-FP
            7'b1010011: if (fmt == 2'b00) begin
                case (funct7)
                    7'b0000000: begin FpuOp = 1'b1; FpuFunc = ADD;  FpuMod = 1'b0; end   //fadd.s
                    7'b0000100: begin FpuOp = 1'b1; FpuFunc = ADD;  FpuMod = 1'b1; end   //fsub.s
                    7'b0001000: begin FpuOp = 1'b1; FpuFunc = MUL;                 end   //fmul.s
                    7'b0001100: begin FpuOp = 1'b1; FpuFunc = DIV;                 end   //fdiv.s
                    7'b0101100: begin FpuOp = 1'b1; FpuFunc = SQRT;                end   //fsqrt.s
                    7'b0010000: begin FpuOp = 1'b1; FpuFunc = SGNJ;                end   //fsgnj/fsgnjn/fsgnjx.s
                    7'b0010100: begin FpuOp = 1'b1; FpuFunc = MINMAX;              end   //fmin/fmax.s
                    7'b1010000: begin FpuOp = 1'b1; FpuFunc = CMP;                 end   //feq/flt/fle.s
                    7'b1100000: begin FpuOp = 1'b1; FpuFunc = F2I; FpuMod = rs2[0]; end  //fcvt.w.s / fcvt.wu.s
                    7'b1101000: begin FpuOp = 1'b1; FpuFunc = I2F; FpuMod = rs2[0]; end  //fcvt.s.w / fcvt.s.wu
                    7'b1110000: begin
                        if (funct3 == 3'b000) FMvXW = 1'b1;                              //fmv.x.w
                        else begin FpuOp = 1'b1; FpuFunc = CLASSIFY; end                 //fclass.s
                    end
                    7'b1111000: FMvWX = 1'b1;                                            //fmv.w.x
                    default: ;
                endcase

                //which register file the result goes to
                if (FpuOp && (FpuFunc == CMP || FpuFunc == CLASSIFY || FpuFunc == F2I))
                    IntWrite = 1'b1;
                else if (FMvXW)
                    IntWrite = 1'b1;
                else if (FpuOp || FMvWX)
                    FRegWrite = 1'b1;

                //which register file the sources come from
                FpuIntA    = FpuOp && (FpuFunc == I2F);
                IntUsesRs1 = FpuIntA || FMvWX;
                FUsesRs1   = (FpuOp && !FpuIntA) || FMvXW;
                FUsesRs2   = FpuOp && (FpuFunc == ADD || FpuFunc == MUL || FpuFunc == DIV ||
                                       FpuFunc == SGNJ || FpuFunc == MINMAX || FpuFunc == CMP);
            end

            //csrrw/csrrs/csrrc (funct3 = 001..011) and the immediate forms (101..111)
            7'b1110011: if (funct3 != 3'b000 && funct3 != 3'b100) begin
                CsrOp      = 1'b1;
                IntWrite   = 1'b1;               //x[rd] = old CSR value (rd = x0 is just discarded)
                IntUsesRs1 = !funct3[2];         //register forms read x[rs1]
            end

            default: ;
        endcase
    end

endmodule
