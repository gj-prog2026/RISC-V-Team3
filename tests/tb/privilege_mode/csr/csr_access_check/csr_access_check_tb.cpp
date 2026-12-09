#include "Vcsr_access_check.h"
#include "tb_common.h"

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Testbench<Vcsr_access_check> tb("csr_access_check");
    auto& top = tb.top;
    const int U = 0, S = 1, M = 3;

    top.Valid = top.CSRValid = top.CSRExists = 1;
    top.CSROp = 2;
    top.mstatus = top.mcounteren = top.scounteren = 0;
    top.CSRAddr = 0x340;
    top.Current_mode = M;

    // An illegal access must still be detected when commit is held.
    auto check = [&](bool legal) {
        bool valid = top.Valid && top.CSRValid;
        for (int commit = 0; commit < 2; commit++) {
            top.Commit = commit;
            tb.eval();
            bool enabled = valid && legal && commit;
            tb.check(top.CSRIllegal, valid && !legal, "CSRIllegal");
            tb.check(top.access_ok, valid && legal, "access_ok");
            tb.check(top.CSRReadEn, enabled && top.CSRReadReq, "CSRReadEn");
            tb.check(top.CSRWriteEn, enabled && top.CSRWriteReq, "CSRWriteEn");
            tb.check(top.CSRRegWriteEn, enabled && top.CSRReadReq && top.CSRRegWriteReq,
                     "CSRRegWriteEn");
        }
    };

    for (int i = 0; i < 8; i++) {
        top.CSRReadReq = i & 1;
        top.CSRRegWriteReq = (i >> 1) & 1;
        top.CSRWriteReq = (i >> 2) & 1;
        check(true);
    }
    top.CSRExists = 0;
    check(false);
    top.Valid = 0;
    check(false);
    top.Valid = 1;
    top.CSRValid = 0;
    check(false);
    top.CSRValid = top.CSRExists = 1;
    top.CSROp = 0;
    check(false);
    top.CSROp = 2;

    auto access = [&](int mode, int addr, bool legal) {
        top.Current_mode = mode;
        top.CSRAddr = addr;
        check(legal);
    };
    access(S, 0x300, false);
    access(U, 0x100, false);
    access(S, 0x100, true);
    access(M, 0x200, false); // Reserved minimum privilege
    access(2, 0x100, false); // Reserved current mode
    access(M, 0xF14, false); // Read-only mhartid
    top.CSRWriteReq = 0;
    access(M, 0xF14, true);
    access(S, 0x180, true);
    top.mstatus = 1u << 20; // TVM
    access(S, 0x180, false);
    access(M, 0x180, true);
    access(S, 0x140, true);

    for (int addr : {1, 2, 3}) {
        top.mstatus = 0;
        access(U, addr, false);
        top.mstatus = 1u << 13; // FS = Initial
        access(U, addr, true);
    }
    // Both halves of instret use counter enable bit 2.
    for (int addr : {0xC02, 0xC82}) {
        top.mcounteren = 0;
        top.scounteren = 4;
        access(M, addr, true);
        access(S, addr, false);
        access(U, addr, false);
        top.mcounteren = 4;
        top.scounteren = 1;
        access(S, addr, true);
        access(U, addr, false);
        top.scounteren = 4;
        access(U, addr, true);
    }
    return tb.finish();
}
