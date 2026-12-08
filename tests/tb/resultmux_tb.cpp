#include "Vresultmux.h"
#include "verilated.h"
#include <cstdio>
#include <cstdint>

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Vresultmux *top = new Vresultmux;
    int errors = 0;

    struct { uint8_t sel; uint32_t alu; uint32_t load; uint32_t pc4; uint32_t expected; const char *name; } tests[] = {
        // distinct values so a wrong selection is obvious
        {0b00, 0xAAAA0001, 0xBBBB0002, 0x00001004, 0xAAAA0001, "ALUResult"},
        {0b01, 0xAAAA0001, 0xBBBB0002, 0x00001004, 0xBBBB0002, "LoadData"},
        {0b10, 0xAAAA0001, 0xBBBB0002, 0x00001004, 0x00001004, "PCPlus4"},
        {0b11, 0xAAAA0001, 0xBBBB0002, 0x00001004, 0x00000000, "unused"},
        // lui/auipc now go through the ALU, so their result arrives on ALUResult
        {0b00, 0x12345000, 0xBBBB0002, 0x00001004, 0x12345000, "lui"},    // lui x5, 0x12345: 0 + ImmExt
        {0b00, 0x00002000, 0xBBBB0002, 0x00001004, 0x00002000, "auipc"},  // auipc at PC=0x1000, imm=1: PC + ImmExt
    };

    for (auto &t : tests) {
        top->ResultSrc = t.sel;
        top->ALUResult = t.alu;
        top->LoadData  = t.load;
        top->PCPlus4   = t.pc4;
        top->eval();                       // combinational: just evaluate, no clock
        bool ok = (top->result == t.expected);
        printf("%s  resultsrc=%d  %-9s  expected=%08x got=%08x\n",
               ok ? "PASS" : "FAIL", t.sel, t.name, t.expected, top->result);
        if (!ok) errors++;
    }

    printf(errors == 0 ? "\nALL TESTS PASSED\n" : "\n%d TEST(S) FAILED\n", errors);

    top->final();
    delete top;
    return errors ? 1 : 0;
}
