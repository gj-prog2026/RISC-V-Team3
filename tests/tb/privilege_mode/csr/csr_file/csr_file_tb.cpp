#include "Vcsr_file.h"
#include "tb_common.h"

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Testbench<Vcsr_file> tb("csr_file");
    auto& top = tb.top;

    top.CSRAddr = top.CSRWriteData = top.CSRWriteEn = 0;
    top.Current_mode = 3;
    top.TrapEnter = top.TrapToS = top.MRETCommit = top.SRETCommit = 0;
    top.TrapPC = top.TrapCause = top.TrapTval = 0;
    top.MSIP = top.MTIP = top.MEIP = top.SEIP = 0;
    top.mtime = 0x123456789ABCDEF0ULL;
    top.FPUFlagsValid = top.FPUFlags = top.FPUStateDirty = top.Retire = 0;

    auto reset = [&]() {
        top.rst = 1;
        tb.tick(top.clk);
        top.rst = 0;
    };
    auto write = [&](int addr, uint32_t data) {
        top.CSRAddr = addr;
        top.CSRWriteData = data;
        top.CSRWriteEn = 1;
        tb.tick(top.clk);
        top.CSRWriteEn = 0;
    };
    auto read = [&](int addr, uint32_t expected, bool exists = true) {
        top.CSRAddr = addr;
        tb.eval();
        tb.check(top.CSRExists, exists, "CSRExists");
        if (!exists) return; // The access checker rejects this address before writeback.
        tb.check(top.CSRReadData, expected, "CSRReadData");
        if (addr != 0x344) tb.check(top.CSRModifyBase, expected, "CSRModifyBase");
    };

    reset();
    read(0x300, 0);
    read(0x301, test_intergral ? 0x40141120 : 0x40140100);
    read(0xF14, 0);
    read(0x777, 0, false);
    read(0xC01, 0x9ABCDEF0);
    read(0xC81, 0x12345678);
    read(0xB00, 0);
    read(0xB02, 0);
    tb.tick(top.clk);
    read(0xC00, 1);
    read(0xC02, 0);
    top.Retire = 1;
    tb.tick(top.clk);
    read(0xC02, 1);

    // Inhibit cycle and retirement counting, then resume across a low-word carry.
    write(0x320, 0xFFFFFFFF);
    read(0x320, 5);
    write(0xB00, 0xFFFFFFFF);
    write(0xB02, 0xFFFFFFFF);
    tb.tick(top.clk);
    read(0xC00, 0xFFFFFFFF);
    read(0xC02, 0xFFFFFFFF);
    write(0x320, 0);
    tb.tick(top.clk);
    read(0xC00, 0);
    read(0xC80, 1);
    read(0xC02, 0);
    read(0xC82, 1);
    write(0xB02, 12);
    read(0xB02, 12); // A CSR write wins over that cycle's retirement
    top.Retire = 0;

    // Writable fields, reserved encodings and supervisor aliases.
    write(0x300, 0x1000); // Reserved MPP
    read(0x300, 0);
    write(0x300, 0xA);
    read(0x100, 2);
    write(0x100, 0);
    read(0x300, 8);
    write(0x305, 0x103);
    read(0x305, 0x100);
    write(0x105, 0x401);
    read(0x105, 0x401);
    write(0x302, 0xFFFFFFFF);
    read(0x302, 0xB3FF);
    write(0x303, 0xFFFFFFFF);
    read(0x303, 0x222);
    write(0x304, 0xFFFFFFFF);
    read(0x304, 0xAAA);
    read(0x104, 0x222);
    write(0x104, 2);
    read(0x304, 0x88A);
    write(0x306, 0xFFFFFFFF);
    write(0x106, 0xFFFFFFFF);
    read(0x306, 7);
    read(0x106, 7);
    write(0x180, 0xFFFFFFFF);
    read(0x180, 0x800FFFFF);
    write(0x180, 0x12345);
    read(0x180, 0);

    // External SEIP affects the read value, but not the software SEIP bit.
    top.MSIP = top.MTIP = top.MEIP = top.SEIP = 1;
    write(0x344, 0x22);
    read(0x344, 0xAAA);
    tb.check(top.CSRModifyBase, 0x8AA, "external SEIP excluded");
    read(0x144, 0x222);
    write(0x144, 0);
    top.MSIP = top.MTIP = top.MEIP = top.SEIP = 0;
    read(0x344, 0x20);
    write(0x344, 0x200);
    read(0x344, 0x200);
    tb.check(top.CSRModifyBase, 0x200, "software SEIP preserved");

    // Trap entry overrides a simultaneous software write and saves the old S-mode.
    write(0x300, 0x20008); // MPRV and MIE
    top.Current_mode = 1;
    top.TrapPC = 0x803;
    top.TrapCause = 5;
    top.TrapTval = 0xDEADBEEF;
    top.TrapEnter = 1;
    write(0x340, 0xABCD);
    top.TrapEnter = 0;
    read(0x340, 0);
    read(0x341, 0x800);
    read(0x342, 5);
    read(0x343, 0xDEADBEEF);
    read(0x300, 0x20880);
    top.Current_mode = 3;
    top.MRETCommit = 1;
    tb.tick(top.clk);
    top.MRETCommit = 0;
    read(0x300, 0x88);

    write(0x300, 0x20002); // MPRV and SIE
    top.Current_mode = 1;
    top.TrapToS = top.TrapEnter = 1;
    top.TrapPC = 0x906;
    top.TrapCause = 0x80000005;
    top.TrapTval = 0;
    tb.tick(top.clk);
    top.TrapToS = top.TrapEnter = 0;
    read(0x141, 0x904);
    read(0x142, 0x80000005);
    read(0x143, 0);
    read(0x300, 0x20120);
    top.SRETCommit = 1;
    tb.tick(top.clk);
    top.SRETCommit = 0;
    read(0x300, 0x22);
    top.Current_mode = 3;

    // A locked TOR entry protects its own address and the previous lower bound.
    write(0x3B0, 0x400);
    write(0x3B1, 0x800);
    write(0x3BF, 0xFFFFFFFF);
    read(0x3BF, 0x3FFFFFFF);
    write(0x3A0, 0xFF028900);
    read(0x3A0, 0x9F008900);
    write(0x3A0, 0);
    write(0x3B0, 0);
    write(0x3B1, 0);
    read(0x3A0, 0x9F008900);
    read(0x3B0, 0x400);
    read(0x3B1, 0x800);
    write(0x747, 7); // RLB cannot be enabled while an entry is locked
    write(0x747, 0);
    read(0x747, 3); // MML and MMWP are sticky
    reset();
    read(0x747, 0);
    read(0x3A0, 0);
    write(0x747, 4);
    write(0x3A3, 0x99000000);
    write(0x3BF, 0x12345);
    tb.check(top.pmpcfg[15], 0x99, "pmpcfg entry 15");
    tb.check(top.pmpaddr[15], 0x12345, "RLB bypasses lock");

    // Check FCSR aliases and same-cycle accumulation of returning FPU flags.
    reset();
    for (int addr : {1, 2, 3}) read(addr, 0, test_intergral);
    write(0x003, 0x63);
    read(0x002, 3, test_intergral);
    read(0x001, 3, test_intergral);
    top.FPUFlagsValid = 1;
    top.FPUFlags = 0x14;
    read(0x003, 0x77, test_intergral);
    tb.tick(top.clk);
    top.FPUFlagsValid = 0;
    tb.check(top.fflags, test_intergral ? 0x17 : 0, "accumulated flags");
    tb.check(top.frm, test_intergral ? 3 : 0, "rounding mode");
    tb.check(top.mstatus, test_intergral ? 0x80006000 : 0, "FS and SD");
    write(0x001, 0);
    read(0x003, 0x60, test_intergral);
    return tb.finish();
}
