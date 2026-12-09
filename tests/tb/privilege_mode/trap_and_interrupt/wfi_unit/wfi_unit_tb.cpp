#include "Vwfi_unit.h"
#include "tb_common.h"

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Testbench<Vwfi_unit> tb("wfi_unit");
    auto& top = tb.top;
    top.rst = 1;
    top.mie = top.mip = 0;
    top.InterruptValid = top.TrapEnter = 0;

    auto cycle = [&](bool commit, uint32_t pc, bool waiting, uint32_t resume) {
        top.WFICommit = commit;
        top.PC = pc;
        tb.tick(top.clk);
        tb.check(top.WFIStall, waiting, "WFIStall");
        tb.check(top.WFIResumePC, resume, "WFIResumePC");
    };
    cycle(1, 0x100, false, 0);
    top.rst = 0;
    cycle(1, 0x100, true, 0x104);
    top.mip = 0x81;
    top.mie = 0x09; // MTIP is disabled and bit 0 is unsupported
    cycle(0, 0x200, true, 0x104);
    top.mie = 0x80;
    cycle(0, 0x200, false, 0x104); // Wake without an eligible trap

    // A pulse on the commit edge must still wake the CPU on the next cycle.
    cycle(1, 0x300, true, 0x304);
    top.mip = 0;
    cycle(0, 0, false, 0x304);

    cycle(1, 0x400, true, 0x404);
    top.mip = 0x80;
    top.InterruptValid = 1;
    cycle(0, 0, true, 0x404);
    cycle(0, 0, true, 0x404);
    top.TrapEnter = 1;
    cycle(0, 0, false, 0x404);

    // An eligible interrupt can disappear before the trap is accepted.
    top.TrapEnter = top.InterruptValid = top.mip = 0;
    cycle(1, 0xFFFFFFFC, true, 0);
    top.mip = top.mie = 0x200;
    top.InterruptValid = 1;
    cycle(0, 0, true, 0);
    top.InterruptValid = top.mip = 0;
    cycle(0, 0, false, 0);
    cycle(1, 0x500, true, 0x504);
    top.rst = 1;
    cycle(0, 0, false, 0);
    return tb.finish();
}
