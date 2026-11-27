#include "Vcache_top.h"
#include "verilated.h"
#include <cstdio>

Vcache_top *top;
int fails = 0;

void tick() {
    top->clk = 0; top->eval();
    top->clk = 1; top->eval();
}

// keep clocking while the cache stalls, then one more clock to finish
void wait_done() {
    top->clk = 0; top->eval();
    while (top->Stall) {
        tick();
        top->clk = 0; top->eval();
    }
}

void store(int funct3, int addr, int data) {
    top->funct3 = funct3;
    top->ALUResult = addr;
    top->WriteData = data;
    top->MemWrite = 1;
    top->MemRead = 0;
    wait_done();
    tick();
    top->MemWrite = 0;
}

void load(int funct3, int addr, unsigned int expected, const char *name) {
    top->funct3 = funct3;
    top->ALUResult = addr;
    top->MemRead = 1;
    top->MemWrite = 0;
    wait_done();
    unsigned int got = top->LoadData;
    tick();
    top->MemRead = 0;

    if (got == expected) printf("PASS %s = %08x\n", name, got);
    else { printf("FAIL %s = %08x, expected %08x\n", name, got, expected); fails++; }
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    top = new Vcache_top;

    // reset
    top->rst = 1; tick(); tick();
    top->rst = 0; tick();

    // funct3: sb/lb = 0, sh/lh = 1, sw/lw = 2, lbu = 4, lhu = 5

    // sw then lw twice (first is a miss, second is a hit)
    store(2, 0x100, 0x12345678);
    load(2, 0x100, 0x12345678, "lw 0x100 (miss)");
    load(2, 0x100, 0x12345678, "lw 0x100 (hit)");

    // sb into each byte of a word
    store(2, 0x200, 0);
    store(0, 0x200, 0x11);
    store(0, 0x201, 0x82);
    store(0, 0x202, 0x7F);
    store(0, 0x203, 0xF0);
    load(2, 0x200, 0xF07F8211, "lw 0x200");
    load(0, 0x201, 0xFFFFFF82, "lb 0x201");
    load(4, 0x201, 0x00000082, "lbu 0x201");
    load(0, 0x202, 0x0000007F, "lb 0x202");
    load(0, 0x203, 0xFFFFFFF0, "lb 0x203");

    // sh into both halves
    store(1, 0x300, 0x8001);
    store(1, 0x302, 0x7FFE);
    load(2, 0x300, 0x7FFE8001, "lw 0x300");
    load(1, 0x300, 0xFFFF8001, "lh 0x300");
    load(5, 0x300, 0x00008001, "lhu 0x300");
    load(1, 0x302, 0x00007FFE, "lh 0x302");

    // 0x300 is in the cache now, store to it and check the cache updated
    store(0, 0x301, 0xAB);
    load(2, 0x300, 0x7FFEAB01, "lw 0x300 after sb");

    // 0x400 and 0x500 use the same cache set
    store(2, 0x400, 0xAAAAAAAA);
    store(2, 0x500, 0xBBBBBBBB);
    load(2, 0x400, 0xAAAAAAAA, "lw 0x400");
    load(2, 0x500, 0xBBBBBBBB, "lw 0x500");
    load(2, 0x400, 0xAAAAAAAA, "lw 0x400 again");

    if (fails == 0) printf("ALL TESTS PASSED\n");
    else printf("%d TESTS FAILED\n", fails);

    delete top;
    return fails;
}
