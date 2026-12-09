#include "Vsystem_decoder.h"
#include "tb_common.h"

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Testbench<Vsystem_decoder> tb("system_decoder");
    auto& top = tb.top;

    enum Kind { OTHER, CSR, CALL, BREAK, MRET, SRET, WFI, FENCE, ILLEGAL };
    auto decode = [&](uint32_t instr, Kind kind, bool rs1 = false, bool rs2 = false) {
        top.instr = instr;
        tb.eval();
        tb.check(top.IsSystem, kind != OTHER, "IsSystem");
        tb.check(top.CSRValid, kind == CSR, "CSRValid");
        tb.check(top.CSRAddr, instr >> 20, "CSRAddr");
        tb.check(top.ECALL, kind == CALL, "ECALL");
        tb.check(top.EBREAK, kind == BREAK, "EBREAK");
        tb.check(top.MRET, kind == MRET, "MRET");
        tb.check(top.SRET, kind == SRET, "SRET");
        tb.check(top.WFI, kind == WFI, "WFI");
        tb.check(top.SFENCE_VMA, kind == FENCE, "SFENCE_VMA");
        tb.check(top.UsesRs1, rs1, "UsesRs1");
        tb.check(top.UsesRs2, rs2, "UsesRs2");
        tb.check(top.IllegalSystem, kind == ILLEGAL, "IllegalSystem");
        if (kind != CSR) {
            tb.check(top.CSROp, 0, "inactive CSROp");
            tb.check(top.CSRImm, 0, "inactive CSRImm");
            tb.check(top.CSRReadReq, 0, "inactive CSR read");
            tb.check(top.CSRWriteReq, 0, "inactive CSR write");
            tb.check(top.CSRRegWrite, 0, "inactive rd write");
        }
    };

    // Cover all six CSR encodings, including x0 and zero immediate cases.
    for (unsigned op : {1u, 2u, 3u}) {
        for (bool imm : {false, true}) {
            for (unsigned src : {0u, 5u, 31u}) {
                for (unsigned rd : {0u, 13u}) {
                    unsigned funct3 = op + (imm ? 4 : 0);
                    uint32_t instr = 0xABC00073 | (src << 15) | (funct3 << 12) | (rd << 7);
                    decode(instr, CSR, !imm && src != 0);
                    tb.check(top.CSROp, op, "CSROp");
                    tb.check(top.CSRImm, imm, "CSRImm");
                    tb.check(top.CSRReadReq, op != 1 || rd != 0, "CSRReadReq");
                    tb.check(top.CSRWriteReq, op == 1 || src != 0, "CSRWriteReq");
                    tb.check(top.CSRRegWrite, rd != 0, "CSRRegWrite");
                }
            }
        }
    }

    decode(0x00000073, CALL);
    decode(0x00100073, BREAK);
    decode(0x30200073, MRET);
    decode(0x10200073, SRET);
    decode(0x10500073, WFI);
    decode(0x12000073, FENCE);
    decode(0x12008073, FENCE, true, false);
    decode(0x12200073, FENCE, false, true);
    decode(0x12208073, FENCE, true, true);
    decode(0x120000F3, ILLEGAL); // SFENCE.VMA requires rd = x0
    decode(0x00008073, ILLEGAL); // ECALL with a nonzero rs1
    decode(0x00004073, ILLEGAL); // Reserved funct3
    decode(0xFFF00073, ILLEGAL);
    decode(0x30200013, OTHER);
    decode(0xABC29293, OTHER);
    return tb.finish();
}
