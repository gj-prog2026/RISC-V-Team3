#include "Vinterrupt_unit.h"
#include "tb_common.h"

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Testbench<Vinterrupt_unit> tb("interrupt_unit");
    auto& top = tb.top;
    const int U = 0, S = 1, M = 3;
    const int priority[] = {11, 3, 7, 9, 1, 5};

    auto expect = [&](int cause, bool supervisor = false) {
        tb.eval();
        tb.check(top.InterruptValid, cause != 0, "InterruptValid");
        tb.check(top.InterruptCause, cause, "InterruptCause");
        tb.check(top.InterruptToS, supervisor, "InterruptToS");
    };

    // Check every pending subset for each privilege mode and global enable setting.
    // Search in priority order, first for a machine target, then a supervisor target.
    top.mie = 0xAAA;
    for (int mode : {U, S, M}) {
        top.Current_mode = mode;
        for (unsigned delegation : {0u, 0x222u, 0x200u, 0x22u}) {
            top.mideleg = delegation;
            for (unsigned status : {0u, 2u, 8u, 10u}) {
                top.mstatus = status;
                for (int subset = 0; subset < 64; subset++) {
                    unsigned pending = 0;
                    for (int i = 0; i < 6; i++)
                        if (subset & (1 << i)) pending |= 1u << priority[i];
                    top.mip = pending;

                    int selected = 0;
                    bool to_s = false;
                    for (int target : {M, S}) {
                        if (mode > target) continue;
                        if (mode == target && !(status & (1u << target))) continue;
                        for (int cause : priority) {
                            unsigned bit = 1u << cause;
                            if (!(pending & bit)) continue;
                            if (bool(delegation & bit) != (target == S)) continue;
                            selected = cause;
                            to_s = target == S;
                            break;
                        }
                        if (selected) break;
                    }
                    expect(selected, to_s);
                }
            }
        }
    }

    top.Current_mode = U;
    top.mideleg = 0x222;
    top.mip = 0xFFFFFFFF;
    top.mie = 0;
    expect(0);
    top.mie = 0x80;
    expect(7);
    top.mie = 0x200;
    expect(9, true);
    top.mie = ~0xAAAu;
    expect(0); // Unsupported interrupt bits
    return tb.finish();
}
