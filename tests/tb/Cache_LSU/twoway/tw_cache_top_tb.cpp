// Stage 2: combined test through tw_cache_top (LSU + 2-way cache + memory)
// funct3: sb/lb = 0, sh/lh = 1, sw/lw = 2, lbu = 4, lhu = 5
#include "Vtw_cache_top.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstdint>

Vtw_cache_top *top;
int fails = 0, tests = 0;

enum { SB = 0, SH = 1, SW = 2 };
enum { LB = 0, LH = 1, LW = 2, LBU = 4, LHU = 5 };

void tick() {
    top->clk = 0; top->eval();
    top->clk = 1; top->eval();
    top->clk = 0; top->eval();
}

// keep clocking while the cache stalls, return how many cycles it stalled
int wait_done() {
    top->eval();
    int n = 0;
    while (top->Stall) {
        tick(); n++;
        if (n > 20) { printf("stuck stalling!\n"); exit(1); }
    }
    return n;
}

int store(int funct3, uint32_t addr, uint32_t data) {
    top->funct3 = funct3;
    top->ALUResult = addr;
    top->WriteData = data;
    top->MemWrite = 1;
    top->MemRead = 0;
    int n = wait_done();
    tick();
    top->MemWrite = 0;
    return n;
}

uint32_t load(int funct3, uint32_t addr, int* stalls = nullptr) {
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

void check_load(int funct3, uint32_t addr, uint32_t expected, const char *name) {
    uint32_t got = load(funct3, addr);
    tests++;
    if (got == expected) printf("PASS %-28s = %08x\n", name, got);
    else { printf("FAIL %-28s = %08x, expected %08x\n", name, got, expected); fails++; }
}

void check(const char* name, bool ok) {
    tests++;
    printf("%s %s\n", ok ? "PASS" : "FAIL", name);
    if (!ok) fails++;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    top = new Vtw_cache_top;

    top->rst = 1; tick(); tick();
    top->rst = 0; tick();

    int s;

    printf("--- sw / lw ---\n");
    store(SW, 0x100, 0xDEADBEEF);
    check_load(LW, 0x100, 0xDEADBEEF, "lw 0x100 (miss)");
    load(LW, 0x100, &s);
    check("lw 0x100 again is a hit (0 stalls)", s == 0);

    printf("--- sb into every byte, then lb / lbu ---\n");
    store(SW, 0x200, 0);
    store(SB, 0x200, 0x11);
    store(SB, 0x201, 0x82);
    store(SB, 0x202, 0x7F);
    store(SB, 0x203, 0xF0);
    check_load(LW,  0x200, 0xF07F8211, "4 sb build one word");
    check_load(LB,  0x201, 0xFFFFFF82, "lb 0x201 (sign ext)");
    check_load(LBU, 0x201, 0x00000082, "lbu 0x201 (zero ext)");

    printf("--- sh into both halves, then lh / lhu ---\n");
    store(SH, 0x300, 0x8001);
    store(SH, 0x302, 0x7FFE);
    check_load(LW,  0x300, 0x7FFE8001, "2 sh build one word");
    check_load(LH,  0x300, 0xFFFF8001, "lh 0x300 (sign ext)");
    check_load(LHU, 0x300, 0x00008001, "lhu 0x300 (zero ext)");

    printf("--- sb / sh on a hit only write their own bytes ---\n");
    store(SW, 0x304, 0x11223344);
    load(LW, 0x304);                         // bring into cache
    store(SB, 0x305, 0xFFFFFFAB);            // upper bits of rs2 are ignored
    check_load(LW, 0x304, 0x1122AB44, "sb 0x305 on a hit");
    store(SH, 0x306, 0xFFFF5566);
    check_load(LW, 0x304, 0x5566AB44, "sh 0x306 on a hit");

    printf("--- same set, two ways, LRU eviction ---\n");
    // 0x400, 0x480, 0x500 are all set 0
    store(SW, 0x400, 0xAAAAAAAA);
    store(SW, 0x480, 0xBBBBBBBB);
    store(SW, 0x500, 0xCCCCCCCC);
    load(LW, 0x400);                         // way 0
    load(LW, 0x480);                         // way 1
    store(SB, 0x481, 0x12);                  // hit way 1
    store(SH, 0x402, 0x3456);                // hit way 0, so 0x480 is LRU
    check_load(LW, 0x400, 0x3456AAAA, "sh hit in way 0");
    check_load(LW, 0x480, 0xBBBB12BB, "sb hit in way 1");
    load(LW, 0x400);                         // make 0x480 LRU again
    load(LW, 0x500, &s);
    check("0x500 misses and evicts the LRU way", s == 2);
    load(LW, 0x400, &s);
    check("0x400 (most recent) survived", s == 0);
    check_load(LB, 0x481, 0x00000012, "evicted sb still in memory");

    if (fails == 0) printf("\nALL %d TESTS PASSED\n", tests);
    else printf("\n%d of %d TESTS FAILED\n", fails, tests);

    delete top;
    return fails != 0;
}
