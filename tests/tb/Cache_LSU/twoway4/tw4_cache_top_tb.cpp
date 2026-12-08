// Stage 2: whole tw4_cache_top (LSU + 2-way 4-word-block cache + memory)
// funct3: sb/lb = 0, sh/lh = 1, sw/lw = 2, lbu = 4, lhu = 5
// blocks are 16 bytes, set = addr[6:4], so +0x80 is the same set
#include "Vtw4_cache_top.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstdint>

Vtw4_cache_top *top;
int fails = 0, tests = 0;

enum { SB = 0, SH = 1, SW = 2 };
enum { LB = 0, LH = 1, LW = 2, LBU = 4, LHU = 5 };

const int MISS = 9;   // 4 words from memory, 2 cycles each, +1

void tick() {
    top->clk = 0; top->eval();
    top->clk = 1; top->eval();
    top->clk = 0; top->eval();
}

// clock while the cache stalls, return how many cycles that was
int wait_done() {
    top->eval();
    int n = 0;
    while (top->Stall) {
        tick(); n++;
        if (n > 30) { printf("stuck stalling!\n"); exit(1); }
    }
    return n;
}

void store(int funct3, uint32_t addr, uint32_t data) {
    top->funct3 = funct3;
    top->ALUResult = addr;
    top->WriteData = data;
    top->MemWrite = 1;
    top->MemRead = 0;
    wait_done();
    tick();
    top->MemWrite = 0;
}

uint32_t load(int funct3, uint32_t addr, int *stalls = nullptr) {
    top->funct3 = funct3;
    top->ALUResult = addr;
    top->MemRead = 1;
    top->MemWrite = 0;
    int n = wait_done();
    uint32_t got = top->LoadData;
    tick();
    top->MemRead = 0;
    if (stalls) *stalls = n;
    return got;
}

void check(const char *name, bool ok) {
    tests++;
    printf("%s %s\n", ok ? "PASS" : "FAIL", name);
    if (!ok) fails++;
}

void check_load(int funct3, uint32_t addr, uint32_t expected, const char *name) {
    uint32_t got = load(funct3, addr);
    tests++;
    if (got == expected) printf("PASS %-34s = %08x\n", name, got);
    else { printf("FAIL %-34s = %08x, expected %08x\n", name, got, expected); fails++; }
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    top = new Vtw4_cache_top;

    top->rst = 1; tick(); tick();
    top->rst = 0; tick();

    int s;

    printf("-- one miss brings in the whole block --\n");
    store(SW, 0x100, 0x11111111);
    store(SW, 0x104, 0x22222222);
    store(SW, 0x10C, 0x44444444);
    load(LW, 0x108, &s);
    check("lw 0x108 misses (fetches the block)", s == MISS);
    load(LW, 0x10C, &s);
    check("lw 0x10C hits, same block", s == 0);
    check_load(LW, 0x100, 0x11111111, "lw 0x100 has the right data");

    printf("-- byte and half loads, sign and zero extension --\n");
    store(SW, 0x208, 0x80FF7F01);
    check_load(LB,  0x20B, 0xFFFFFF80, "lb 0x20B (miss, sign ext)");
    check_load(LBU, 0x20B, 0x00000080, "lbu 0x20B (zero ext)");
    check_load(LH,  0x20A, 0xFFFF80FF, "lh 0x20A (sign ext)");
    check_load(LHU, 0x208, 0x00007F01, "lhu 0x208 (zero ext)");

    printf("-- sb / sh into a cached word --\n");
    store(SW, 0x304, 0);
    store(SW, 0x308, 0);
    load(LW, 0x300);                          // bring the block in
    store(SB, 0x304, 0x11);
    store(SB, 0x305, 0x82);
    store(SB, 0x306, 0x7F);
    store(SB, 0x307, 0xFFFFFFF0);             // upper bits of rs2 are ignored
    check_load(LW, 0x304, 0xF07F8211, "4 sb build one word");
    store(SH, 0x308, 0x8001);
    store(SH, 0x30A, 0xFFFF7FFE);
    check_load(LW, 0x308, 0x7FFE8001, "2 sh build one word");
    check_load(LW, 0x304, 0xF07F8211, "word next to it unchanged");

    printf("-- two ways of one set, and LRU eviction --\n");
    // 0x400, 0x480, 0x500 are all set 0
    store(SW, 0x404, 0xAAAAAAAA);
    store(SW, 0x484, 0xBBBBBBBB);
    store(SW, 0x504, 0xCCCCCCCC);
    load(LW, 0x400);                          // way 0
    load(LW, 0x480);                          // way 1
    store(SH, 0x406, 0x3456);                 // store hit in way 0
    store(SB, 0x485, 0x12);                   // store hit in way 1
    check_load(LW, 0x404, 0x3456AAAA, "sh hit in way 0");
    check_load(LW, 0x484, 0xBBBB12BB, "sb hit in way 1");
    // last touch was 0x484, so the 0x400 block is LRU now
    load(LW, 0x500, &s);
    check("third tag 0x500 misses", s == MISS);
    load(LW, 0x484, &s);
    check("0x480 block (most recent) kept", s == 0);
    load(LW, 0x404, &s);
    check("0x400 block (LRU) evicted", s == MISS);
    check_load(LW, 0x404, 0x3456AAAA, "evicted store still in memory");

    if (fails == 0) printf("\nALL %d TESTS PASSED\n", tests);
    else printf("\n%d of %d TESTS FAILED\n", fails, tests);

    delete top;
    return fails != 0;
}
