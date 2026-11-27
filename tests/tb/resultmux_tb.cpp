#include "Vresultmux.h"
#include "verilated.h"
#include <cstdio>
#include <cstdint>

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Vresultmux *top = new Vresultmux;
    int errors = 0;

    // Distinct values so a wrong selection is obvious
    top->aluresult = 0xAAAA0001;
    top->readdata  = 0xBBBB0002;
    top->pcplus4   = 0x00001004;
    top->immext    = 0x12345000;   // e.g. lui x5, 0x12345
    top->pctarget  = 0x00002000;   // e.g. auipc at PC=0x1000, imm=1

    struct { uint8_t sel; uint32_t expected; const char *name; } tests[] = {
        {0b000, 0xAAAA0001, "ALUResult"},
        {0b001, 0xBBBB0002, "ReadData"},
        {0b010, 0x00001004, "PCPlus4"},
        {0b011, 0x12345000, "ImmExt"},
        {0b100, 0x00002000, "PCTarget"},
        {0b101, 0x00000000, "unused"},
        {0b110, 0x00000000, "unused"},
        {0b111, 0x00000000, "unused"},
    };

    for (auto &t : tests) {
        top->resultsrc = t.sel;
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