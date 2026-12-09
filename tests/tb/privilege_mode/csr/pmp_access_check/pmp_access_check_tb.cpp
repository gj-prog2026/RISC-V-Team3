#include "Vpmp_access_check.h"
#include "tb_common.h"

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Testbench<Vpmp_access_check> tb("pmp_access_check");
    auto& top = tb.top;
    const int U = 0, S = 1, M = 3;
    const int R = 1, W = 2, X = 4;
    const int TOR = 0x08, NA4 = 0x10, NAPOT = 0x18, LOCK = 0x80;

    auto clear = [&]() {
        for (int i = 0; i < 16; i++) {
            top.pmpcfg[i] = 0;
            top.pmpaddr[i] = 0;
        }
        top.mseccfg = 0;
    };
    auto access = [&](int mode, int op, uint64_t addr, int size, bool fault) {
        top.Mode = mode;
        top.Access = op;
        top.Address = addr;
        top.Size = size;
        tb.eval();
        tb.check(top.Fault, fault, "Fault");
    };

    clear();
    access(U, 0, 0, 3, false);
    access(S, R, 0, 2, true);
    access(M, X, 0, 2, false);
    access(M, W, 0xFFFFFFFC, 2, false);
    access(M, R, 0xFFFFFFFE, 2, true);
    access(M, X, 0x100000000ULL, 2, true);
    access(M, R, 0, 3, true);
    top.mseccfg = 2; // MMWP
    access(M, R, 0, 0, true);
    top.mseccfg = 1; // MML
    access(M, X, 0, 2, true);
    access(M, R, 0, 2, false);

    // TOR covers [0x1000, 0x2000). A partial match fails the whole access.
    clear();
    top.pmpaddr[0] = 0x1000 >> 2;
    top.pmpaddr[1] = 0x2000 >> 2;
    top.pmpcfg[1] = TOR | R | X;
    access(S, X, 0x1000, 2, false);
    access(S, R, 0x0FFF, 1, true);
    access(U, R, 0x1FFF, 0, false);
    access(U, R, 0x1FFF, 1, true);
    access(U, R, 0x2000, 0, true);
    access(U, R | W, 0x1000, 2, true);
    access(M, W, 0x1000, 2, false);
    top.pmpcfg[1] |= LOCK;
    access(M, W, 0x1000, 2, true);

    // A higher priority NA4 entry overrides a 16-byte NAPOT region.
    clear();
    top.pmpaddr[15] = (0x3000 >> 2) | 1;
    top.pmpcfg[15] = NAPOT | R | W;
    access(S, R | W, 0x300C, 2, false);
    access(S, R, 0x3010, 0, true);
    top.pmpaddr[0] = 0x3004 >> 2;
    top.pmpcfg[0] = NA4 | X;
    access(S, R, 0x3004, 2, true);
    access(S, X, 0x3004, 2, false);
    access(S, R, 0x3003, 1, true);
    access(S, R, 0x3008, 2, false);

    // MML distinguishes machine-only, supervisor/user and shared regions.
    clear();
    top.mseccfg = 1;
    top.pmpcfg[0] = NA4 | R;
    access(S, R, 0, 2, false);
    access(M, R, 0, 2, true);
    top.pmpcfg[0] |= LOCK;
    access(M, R, 0, 2, false);
    access(U, R, 0, 2, true);
    top.pmpcfg[0] = NA4 | W;
    access(M, R | W, 0, 2, false);
    access(S, R, 0, 2, false);
    access(S, W, 0, 2, true);
    top.pmpcfg[0] = LOCK | NA4 | W | X;
    access(M, R | X, 0, 2, false);
    access(U, X, 0, 2, false);
    access(U, R, 0, 2, true);
    return tb.finish();
}
