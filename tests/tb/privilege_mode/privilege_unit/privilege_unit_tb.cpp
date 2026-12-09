#include "Vprivilege_unit.h"
#include "tb_common.h"

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Testbench<Vprivilege_unit> tb("privilege_unit");
    auto& top = tb.top;
    const int U = 0, S = 1, M = 3;

    // Start each transaction with an empty commit slot and no external events.
    auto clear = [&]() {
        top.rst = top.Valid = 0;
        top.PC = top.Instr = top.RS1Data = 0;
        top.CSRValid = top.CSRAddr = top.CSROp = top.CSRImm = top.uimm = 0;
        top.CSRReadReq = top.CSRWriteReq = top.CSRRegWriteReq = 0;
        top.ECALL = top.EBREAK = top.MRET = top.SRET = top.WFI = top.SFENCE_VMA = 0;
        top.IllegalInstruction = top.IllegalSystem = 0;
        top.FetchFaultValid = top.FetchFaultCause = top.FetchFaultTval = 0;
        top.InstrAddrMisaligned = top.TargetAddress = 0;
        top.DataFaultValid = top.DataFaultCause = top.DataFaultTval = 0;
        top.MSIP = top.MTIP = top.MEIP = top.SEIP = 0;
        top.mtime = 0;
        top.TrapReady = 1;
        top.InterruptBoundary = top.InterruptPC = 0;
        top.FPInstruction = top.FPUFlagsValid = top.FPUFlags = top.FPUStateDirty = 0;
        top.FetchRequest = top.DataRead = top.DataWrite = top.DataSize = 0;
        top.WalkRead = top.WalkWrite = 0;
        top.FetchPA = top.DataPA = top.WalkPA = 0;
    };
    auto reset = [&]() {
        clear();
        top.rst = 1;
        tb.tick(top.clk);
        tb.check(top.Current_mode, M, "reset mode");
        tb.check(top.WFIStall, 0, "reset WFI");
        clear();
    };
    auto instruction = [&](uint32_t pc) {
        clear();
        top.Valid = 1;
        top.PC = pc;
    };
    auto csr = [&](int addr, int op, uint32_t value, bool read, bool write) {
        instruction(0x800);
        top.CSRValid = 1;
        top.CSRAddr = addr;
        top.CSROp = op;
        top.RS1Data = value;
        top.CSRReadReq = top.CSRRegWriteReq = read;
        top.CSRWriteReq = write;
    };

    // Sample combinational commit decisions and old CSR data before the clock edge.
    auto check_serialise = [&]() {
        tb.eval();
        tb.check(top.NormalCommit, 1, "NormalCommit");
        tb.check(top.Retire, 1, "Retire");
        tb.check(top.TrapEnter, 0, "unexpected trap");
        tb.check(top.TrapFlush, 0, "unexpected trap flush");
        tb.check(top.PrivilegeFlush, 1, "serialisation flush");
        tb.check(top.RedirectValid, 1, "serialisation redirect");
        tb.check(top.RedirectPC, top.PC + 4, "next instruction");
    };
    auto commit_csr = [&]() {
        check_serialise();
        tb.check(top.CSRReadEn, top.CSRReadReq, "CSRReadEn");
        tb.check(top.CSRRegWriteEn, top.CSRRegWriteReq, "CSRRegWriteEn");
        uint32_t old = top.CSRResult;
        tb.tick(top.clk);
        return old;
    };
    auto write = [&](int addr, uint32_t value) {
        csr(addr, 1, value, false, true);
        tb.check(commit_csr(), 0, "CSRRW with rd = x0");
    };
    auto read = [&](int addr, uint32_t expected) {
        csr(addr, 2, 0, true, false);
        tb.check(commit_csr(), expected, "CSR readback");
    };
    auto trap = [&](uint32_t vector) {
        tb.eval();
        tb.check(top.TrapEnter, 1, "TrapEnter");
        tb.check(top.TrapFlush, 1, "TrapFlush");
        tb.check(top.PrivilegeFlush, 1, "PrivilegeFlush");
        tb.check(top.RedirectValid, 1, "trap redirect");
        tb.check(top.RedirectPC, vector, "trap vector");
        tb.check(top.NormalCommit, 0, "trap blocks commit");
        tb.check(top.Retire, 0, "trap blocks retirement");
        tb.check(top.CSRRegWriteEn, 0, "trap blocks rd writeback");
        tb.tick(top.clk);
    };
    auto xret = [&](bool machine, uint32_t target, int mode) {
        instruction(0x180);
        top.MRET = machine;
        top.SRET = !machine;
        tb.eval();
        tb.check(top.Retire, 1, "return retires");
        tb.check(top.NormalCommit, 0, "return has its own commit");
        tb.check(top.TrapEnter, 0, "legal return");
        tb.check(top.TrapFlush, 1, "return flush");
        tb.check(top.RedirectValid, 1, "return redirect");
        tb.check(top.RedirectPC, target, "return PC");
        tb.tick(top.clk);
        tb.check(top.Current_mode, mode, "restored mode");
    };

    // A blocked CSR write must leave storage unchanged. Flushed slots cannot trap.
    reset();
    csr(0x340, 1, 0x1234, true, true);
    top.TrapReady = 0;
    tb.eval();
    tb.check(top.RedirectPending, 1, "held CSR");
    tb.check(top.RedirectValid, 0, "no early redirect");
    tb.check(top.CSRRegWriteEn, 0, "no early writeback");
    tb.check(top.Retire, 0, "no early retirement");
    tb.tick(top.clk);
    read(0x340, 0);
    clear();
    top.ECALL = 1;
    tb.eval();
    tb.check(top.TrapEnter, 0, "invalid ECALL");
    tb.check(top.Retire, 0, "invalid slot");

    // Check the immediate operand and the separate read and modify values for mip.
    write(0x340, 0x100);
    csr(0x340, 2, 0xFFFFFFFF, true, true);
    top.CSRImm = 1;
    top.uimm = 5;
    tb.check(commit_csr(), 0x100, "CSRRSI old value");
    read(0x340, 0x105);
    csr(0x344, 2, 2, true, true);
    top.SEIP = 1;
    tb.check(commit_csr(), 0x200, "CSRRS sees external SEIP");
    read(0x344, 2);
    csr(0x344, 3, 2, true, true);
    top.SEIP = 1;
    tb.check(commit_csr(), 0x202, "CSRRC sees external SEIP");
    read(0x344, 0);

    write(0x180, 0x80012345);
    tb.check(top.SatpMode, 1, "Sv32 mode");
    tb.check(top.SatpPPN, 0x12345, "root PPN");
    instruction(0x300);
    top.SFENCE_VMA = 1;
    check_serialise();
    tb.check(top.SFENCE_VMACommit, 1, "SFENCE.VMA commit");
    tb.tick(top.clk);

    // MPRV applies to data only. Page-table walks always use S-mode permissions.
    reset();
    write(0x300, 1u << 17);
    auto access = [&](bool store, bool data_fault, bool walk_fault) {
        clear();
        top.FetchRequest = top.WalkRead = 1;
        top.DataRead = !store;
        top.DataWrite = store;
        top.FetchPA = top.DataPA = top.WalkPA = 0x1000;
        top.DataSize = 2;
        tb.eval();
        tb.check(top.FetchPMPFault, 0, "M-mode fetch");
        tb.check(top.DataPMPFault, data_fault, "MPRV data access");
        tb.check(top.WalkPMPFault, walk_fault, "page-table walk");
    };
    access(false, true, true);
    write(0x3B0, 0x400);
    write(0x3A0, 0x11); // NA4, read-only
    access(false, false, false);
    access(true, true, false);

    // Enter U-mode, delegate ECALL to S-mode and return past the faulting instruction.
    reset();
    write(0x105, 0x401);
    write(0x302, 1u << 8);
    write(0x341, 0x700);
    xret(true, 0x700, U);
    instruction(0x700);
    top.ECALL = 1;
    trap(0x400);
    tb.check(top.Current_mode, S, "delegated ECALL");
    read(0x141, 0x700);
    read(0x142, 8);
    write(0x141, 0x704);
    xret(false, 0x704, U);
    instruction(0x704);
    top.WFI = 1;
    top.Instr = 0x10500073;
    trap(0);
    tb.check(top.Current_mode, M, "illegal U-mode WFI");
    tb.check(top.WFIStall, 0, "illegal WFI cannot sleep");
    read(0x342, 2);
    read(0x343, 0x10500073);

    // In S-mode, TVM, TW and TSR can each turn a privileged instruction into a trap.
    for (int bit : {20, 21, 22}) {
        reset();
        write(0x300, (1u << bit) | (1u << 11)); // MPP = S
        write(0x341, 0x600);
        xret(true, 0x600, S);
        instruction(0x600);
        top.SFENCE_VMA = bit == 20;
        top.WFI = bit == 21;
        top.SRET = bit == 22;
        top.Instr = bit == 20 ? 0x12000073 : bit == 21 ? 0x10500073 : 0x10200073;
        trap(0);
        tb.check(top.Current_mode, M, "restricted S-mode instruction");
        tb.check(top.WFIStall, 0, "restricted WFI cannot sleep");
        read(0x342, 2);
        read(0x341, 0x600);
    }

    // A held fault cannot modify the CSR or retire, even when a write is requested.
    reset();
    write(0x305, 0x101);
    csr(0x340, 1, 0xBAD, true, true);
    top.FetchFaultValid = top.IllegalInstruction = 1;
    top.FetchFaultCause = 1;
    top.FetchFaultTval = 0x800;
    top.TrapReady = 0;
    tb.eval();
    tb.check(top.RedirectPending, 1, "held fault");
    tb.check(top.TrapEnter, 0, "wait for TrapReady");
    tb.check(top.NormalCommit, 0, "fault blocks CSR write");
    tb.tick(top.clk);
    top.TrapReady = 1;
    trap(0x100);
    read(0x340, 0);
    read(0x341, 0x800);
    read(0x342, 1);
    read(0x343, 0x800);

    // Stop fetching on a request, but accept it only after the pipeline drains.
    reset();
    write(0x305, 0x101);
    write(0x304, 0x888);
    write(0x300, 8);
    instruction(0x63C);
    top.MEIP = top.MSIP = top.MTIP = 1;
    top.InterruptPC = 0x640;
    tb.eval();
    tb.check(top.InterruptRequest, 1, "pending machine interrupt");
    tb.check(top.TrapEnter, 0, "oldest instruction finishes first");
    tb.check(top.NormalCommit, 1, "ordinary instruction commits");
    tb.tick(top.clk);
    top.Valid = 0;
    tb.eval();
    tb.check(top.TrapEnter, 0, "wait for interrupt boundary");
    top.InterruptBoundary = 1;
    trap(0x12C);
    read(0x341, 0x640);
    read(0x342, 0x8000000B);

    // A delegated external interrupt from U-mode selects the supervisor vector.
    reset();
    write(0x105, 0x401);
    write(0x303, 0x200);
    write(0x304, 0x200);
    write(0x341, 0x700);
    xret(true, 0x700, U);
    clear();
    top.SEIP = top.InterruptBoundary = 1;
    top.InterruptPC = 0x704;
    trap(0x424);
    tb.check(top.Current_mode, S, "delegated SEIP");
    read(0x141, 0x704);
    read(0x142, 0x80000009);
    xret(false, 0x704, U);

    // WFI can wake without trapping when MIE is clear.
    reset();
    write(0x304, 0x80);
    instruction(0x240);
    top.WFI = 1;
    check_serialise();
    tb.tick(top.clk);
    clear();
    top.MTIP = 1;
    tb.eval();
    tb.check(top.WFIStall, 1, "WFI waits");
    tb.check(top.InterruptRequest, 0, "MIE disabled");
    tb.check(top.TrapEnter, 0, "wake without trap");
    tb.tick(top.clk);
    tb.check(top.WFIStall, 0, "WFI resumed");

    // With MIE set, use the saved WFI resume PC even if TrapReady is delayed.
    write(0x300, 8);
    write(0x305, 0x101);
    instruction(0x324);
    top.WFI = 1;
    tb.tick(top.clk);
    clear();
    top.MTIP = 1;
    top.TrapReady = 0;
    top.InterruptPC = 0xDEAD0000;
    tb.tick(top.clk);
    tb.check(top.InterruptRequest, 1, "eligible timer interrupt");
    tb.check(top.TrapEnter, 0, "delayed interrupt");
    tb.check(top.WFIStall, 1, "waiting for trap acceptance");
    top.TrapReady = 1;
    trap(0x11C);
    tb.check(top.WFIStall, 0, "trap ends WFI");
    read(0x341, 0x328);
    read(0x342, 0x80000007);

    // A returning FP result can contribute flags on the same cycle as a CSR read.
    reset();
    write(0x300, 1u << 13);
    csr(0x003, 2, 0, true, false);
    top.Instr = 0x003020F3;
    top.FPUFlagsValid = 1;
    top.FPUFlags = 0x14;
    if (test_intergral) {
        tb.check(commit_csr(), 0x14, "same-cycle FP flags");
        tb.check(top.fflags, 0x14, "stored FP flags");
        tb.check(top.mstatus, 0x80006000, "dirty FP state");
    }
    else {
        tb.eval();
        tb.check(top.CSRReadEn, 0, "absent FCSR read blocked");
        tb.check(top.CSRResult, 0, "absent FCSR cannot return flags");
        trap(0);
        read(0x342, 2);
        read(0x343, 0x003020F3);
    }
    return tb.finish();
}
