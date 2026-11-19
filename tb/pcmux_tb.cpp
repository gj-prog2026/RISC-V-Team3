#include "VPCmux.h"
#include "verilated.h"
#include <cstdio>
#include <cstdint>

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    VPCmux *top = new VPCmux;
    int errors = 0;

    top->pcplus4   = 0x00001004;
    top->pctarget  = 0x00002000;

    struct { uint8_t sel; uint32_t alu; uint32_t expected; const char *name; } tests[] = {
        {0b00, 0x00001235, 0x00001004, "PCPlus4"},
        {0b01, 0x00001235, 0x00002000, "PCTarget"},
        {0b10, 0x00001235, 0x00001234, "jalr odd (bit0 cleared)"},
        {0b10, 0x00003000, 0x00003000, "jalr even (unchanged)"},
        {0b10, 0xFFFFFFFF, 0xFFFFFFFE, "jalr all ones"},
        {0b11, 0x00001235, 0x00001004, "unused -> PCPlus4"},
    };

    for (auto &t : tests) {
        top->pcsrc = t.sel;
        top->aluresult = t.alu;
        top->eval();
        bool ok = (top->pcnext == t.expected);
        printf("%s  pcsrc=%d  %-24s expected=%08x got=%08x\n",
               ok ? "PASS" : "FAIL", t.sel, t.name, t.expected, top->pcnext);
        if (!ok) errors++;
    }

    printf(errors == 0 ? "\nALL TESTS PASSED\n" : "\n%d TEST(S) FAILED\n", errors);
    top->final();
    delete top;
    return errors ? 1 : 0;
}