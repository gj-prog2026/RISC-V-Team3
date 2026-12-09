#include "Vcsr_alu.h"
#include "tb_common.h"

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Testbench<Vcsr_alu> tb("csr_alu");
    auto& top = tb.top;

    // Model mip with an external SEIP bit that must not be copied into the CSR.
    top.CSRReadData = 0x80000215;
    top.CSRModifyBase = 0x80000015;
    top.RS1Data = 0x4000000E;
    top.uimm = 31;
    const uint32_t reg_result[] = {0, 0x4000000E, 0xC000001F, 0x80000011};
    const uint32_t imm_result[] = {0, 0x1F, 0x8000001F, 0x80000000};

    for (int op = 0; op < 4; op++) {
        top.CSROp = op;
        for (int i = 0; i < 8; i++) {
            top.CSRImm = i & 1;
            top.CSRReadReq = (i >> 1) & 1;
            top.access_ok = (i >> 2) & 1;
            tb.eval();
            // Write data is combinational. Permission and read request gate CSRResult.
            tb.check(top.CSRWriteData, top.CSRImm ? imm_result[op] : reg_result[op], "CSRWriteData");
            tb.check(top.CSRResult, top.access_ok && top.CSRReadReq ? 0x80000215 : 0, "CSRResult");
        }
    }

    top.uimm = 0;
    for (int op : {2, 3}) {
        top.CSROp = op;
        tb.eval();
        tb.check(top.CSRWriteData, 0x80000015, "zero immediate preserves modify base");
    }
    return tb.finish();
}
