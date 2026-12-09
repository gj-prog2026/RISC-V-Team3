#include "Vtrap_controller_unit.h"
#include "tb_common.h"

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Testbench<Vtrap_controller_unit> tb("trap_controller_unit");
    auto& top = tb.top;

    top.Current_mode = 3;
    top.ExceptionCause = 5;
    top.ExceptionPC = 0x800;
    top.ExceptionTval = 0xDEADBEEF;
    top.InterruptCause = 7;
    top.InterruptPC = 0x904;
    top.InterruptToS = 0;
    top.medeleg = 1u << 5;
    top.mtvec = 0x101;
    top.stvec = 0x401;
    top.mepc = 0xA10;
    top.sepc = 0xB20;
    top.ReturnValid = 1;
    top.TrapReady = 1;
    top.ExceptionValid = top.InterruptValid = top.MRET = top.SRET = 0;

    enum Event { NONE, EXCEPTION, IRQ, MRET, SRET };
    auto expect = [&](Event event, uint32_t target, bool to_s = false) {
        tb.eval();
        bool trap = event == EXCEPTION || event == IRQ;
        tb.check(top.TrapEnter, trap, "TrapEnter");
        tb.check(top.TrapToS, to_s, "TrapToS");
        tb.check(top.TrapPC, event == EXCEPTION ? 0x800 : event == IRQ ? 0x904 : 0, "TrapPC");
        uint32_t irq_cause = 0x80000000u | top.InterruptCause;
        tb.check(top.TrapCause, event == EXCEPTION ? 5u : event == IRQ ? irq_cause : 0, "TrapCause");
        tb.check(top.TrapTval, event == EXCEPTION ? 0xDEADBEEF : 0, "TrapTval");
        tb.check(top.MRETCommit, event == MRET, "MRETCommit");
        tb.check(top.SRETCommit, event == SRET, "SRETCommit");
        tb.check(top.RedirectValid, event != NONE, "RedirectValid");
        tb.check(top.RedirectPC, target, "RedirectPC");
        tb.check(top.TrapFlush, event != NONE, "TrapFlush");
    };
    expect(NONE, 0);
    top.ExceptionValid = 1;
    expect(EXCEPTION, 0x100); // M-mode cannot delegate an exception to S-mode
    top.Current_mode = 1;
    expect(EXCEPTION, 0x400, true);
    top.Current_mode = 0;
    expect(EXCEPTION, 0x400, true);
    top.medeleg = 1u << 4;
    expect(EXCEPTION, 0x100);

    // Exceptions take priority over returns, and returns take priority over interrupts.
    top.TrapReady = 0;
    top.MRET = top.InterruptValid = 1;
    expect(NONE, 0);
    top.TrapReady = 1;
    expect(EXCEPTION, 0x100);
    top.ExceptionValid = 0;
    top.Current_mode = 3;
    expect(MRET, 0xA10);
    top.MRET = 0;
    top.SRET = 1;
    expect(SRET, 0xB20);
    top.ReturnValid = 0;
    expect(IRQ, 0x11C);
    top.SRET = 0;

    // Only interrupts use BASE + 4 * cause in vectored mode.
    top.mtvec = 0x100;
    expect(IRQ, 0x100);
    top.Current_mode = 1;
    top.InterruptToS = 1;
    top.InterruptCause = 5;
    expect(IRQ, 0x414, true);
    top.stvec = 0x400;
    expect(IRQ, 0x400, true);
    top.TrapReady = 0;
    expect(NONE, 0);
    return tb.finish();
}
