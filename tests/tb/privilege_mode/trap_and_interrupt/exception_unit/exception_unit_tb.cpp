#include "Vexception_unit.h"
#include "tb_common.h"

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Testbench<Vexception_unit> tb("exception_unit");
    auto& top = tb.top;

    top.Valid = 1;
    top.PC = 0x80000100;
    top.Instr = 0xC0011073;
    top.Current_mode = 3;
    top.IllegalInstruction = top.IllegalSystem = top.CSRIllegal = top.IllegalPrivileged = 0;
    top.ECALL = top.EBREAK = top.InstrAddrMisaligned = 0;
    top.FetchFaultValid = top.DataFaultValid = 0;
    top.FetchFaultCause = 1;
    top.FetchFaultTval = 0x80000102;
    top.TargetAddress = 0x1002;
    top.DataFaultCause = 5;
    top.DataFaultTval = 0xABCDEF01;

    auto expect = [&](int cause, uint32_t tval) {
        tb.eval();
        bool valid = cause >= 0;
        tb.check(top.ExceptionValid, valid, "ExceptionValid");
        tb.check(top.ExceptionCause, valid ? cause : 0, "ExceptionCause");
        tb.check(top.ExceptionPC, valid ? top.PC : 0, "ExceptionPC");
        tb.check(top.ExceptionTval, tval, "ExceptionTval");
    };
    expect(-1, 0);

    // Inject the pipeline's fault metadata directly, including page fault causes.
    top.DataFaultValid = 1;
    for (int cause : {4, 5, 6, 7, 13, 15}) {
        top.DataFaultCause = cause;
        expect(cause, top.DataFaultTval);
    }
    top.DataFaultValid = 0;
    top.EBREAK = 1;
    expect(3, top.PC);
    top.EBREAK = 0;
    top.ECALL = 1;
    top.Current_mode = 0;
    expect(8, 0);
    top.Current_mode = 1;
    expect(9, 0);
    top.Current_mode = 3;
    expect(11, 0);
    top.ECALL = 0;

    // A higher priority fault must also replace the lower priority trap value.
    top.DataFaultValid = 1;
    top.InstrAddrMisaligned = 1;
    expect(0, top.TargetAddress);
    for (auto* source : {&top.IllegalInstruction, &top.IllegalSystem,
                         &top.CSRIllegal, &top.IllegalPrivileged}) {
        *source = 1;
        expect(2, top.Instr);
        *source = 0;
    }
    top.IllegalInstruction = 1;
    top.FetchFaultValid = 1;
    expect(1, top.FetchFaultTval);
    top.FetchFaultCause = 12;
    expect(12, top.FetchFaultTval);
    top.Valid = 0;
    expect(-1, 0);
    return tb.finish();
}
