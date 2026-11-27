// Stage 2: combined test through tw_cache_top (LSU + 2-way cache + memory)
// funct3: sb/lb = 0, sh/lh = 1, sw/lw = 2, lbu = 4, lhu = 5
#include "Vtw_cache_top.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstdint>

Vtw_cache_top *top;
int fails = 0;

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
    if (got == expected) printf("PASS %-28s = %08x\n", name, got);
    else { printf("FAIL %-28s = %08x, expected %08x\n", name, got, expected); fails++; }
}

void check(const char* name, bool ok) {
    printf("%s %s\n", ok ? "PASS" : "FAIL", name);
    if (!ok) fails++;
}

// ---- byte-level reference memory for the random test ----
uint8_t ref[4096];
uint32_t ref_load(int f3, uint32_t a) {
    switch (f3) {
        case LB:  return (uint32_t)(int32_t)(int8_t)ref[a];
        case LBU: return ref[a];
        case LH:  return (uint32_t)(int32_t)(int16_t)(ref[a] | (ref[a+1] << 8));
        case LHU: return ref[a] | (ref[a+1] << 8);
        default:  return ref[a] | (ref[a+1] << 8) | (ref[a+2] << 16) | ((uint32_t)ref[a+3] << 24);
    }
}
void ref_store(int f3, uint32_t a, uint32_t v) {
    int n = (f3 == SB) ? 1 : (f3 == SH) ? 2 : 4;
    for (int i = 0; i < n; i++) ref[a + i] = (v >> (8 * i)) & 0xFF;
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

    printf("--- sb into every byte, then lb/lbu ---\n");
    store(SW, 0x200, 0);
    store(SB, 0x200, 0x11);
    store(SB, 0x201, 0x82);
    store(SB, 0x202, 0x7F);
    store(SB, 0x203, 0xF0);
    check_load(LW,  0x200, 0xF07F8211, "lw 0x200");
    check_load(LB,  0x200, 0x00000011, "lb 0x200");
    check_load(LB,  0x201, 0xFFFFFF82, "lb 0x201 (sign ext)");
    check_load(LBU, 0x201, 0x00000082, "lbu 0x201 (zero ext)");
    check_load(LB,  0x202, 0x0000007F, "lb 0x202");
    check_load(LB,  0x203, 0xFFFFFFF0, "lb 0x203 (sign ext)");
    check_load(LBU, 0x203, 0x000000F0, "lbu 0x203 (zero ext)");

    printf("--- sh into both halves, then lh/lhu ---\n");
    store(SH, 0x300, 0x8001);
    store(SH, 0x302, 0x7FFE);
    check_load(LW,  0x300, 0x7FFE8001, "lw 0x300");
    check_load(LH,  0x300, 0xFFFF8001, "lh 0x300 (sign ext)");
    check_load(LHU, 0x300, 0x00008001, "lhu 0x300 (zero ext)");
    check_load(LH,  0x302, 0x00007FFE, "lh 0x302");
    check_load(LHU, 0x302, 0x00007FFE, "lhu 0x302");
    store(SH, 0x302, 0xC0DE);
    check_load(LH,  0x302, 0xFFFFC0DE, "lh 0x302 after sh (hit)");

    printf("--- sb/sh only write their own bytes (rs2 upper bits ignored) ---\n");
    store(SW, 0x304, 0x11223344);
    load(LW, 0x304);                         // bring into cache
    store(SB, 0x305, 0xFFFFFFAB);
    check_load(LW, 0x304, 0x1122AB44, "sb 0x305 on a hit");
    store(SH, 0x306, 0xFFFF5566);
    check_load(LW, 0x304, 0x5566AB44, "sh 0x306 on a hit");

    printf("--- same set, two ways: sub-word ops on both ---\n");
    // 0x400, 0x480, 0x500 are all set 0
    store(SW, 0x400, 0xAAAAAAAA);
    store(SW, 0x480, 0xBBBBBBBB);
    store(SW, 0x500, 0xCCCCCCCC);
    load(LW, 0x400);                         // way 0
    load(LW, 0x480);                         // way 1
    store(SB, 0x481, 0x12);                  // hit way 1
    store(SH, 0x402, 0x3456);                // hit way 0
    load(LW, 0x400, &s);
    check("0x400 still a hit", s == 0);
    check_load(LW,  0x400, 0x3456AAAA, "lw 0x400 (way 0)");
    check_load(LW,  0x480, 0xBBBB12BB, "lw 0x480 (way 1)");
    check_load(LBU, 0x481, 0x00000012, "lbu 0x481 (way 1)");
    check_load(LHU, 0x402, 0x00003456, "lhu 0x402 (way 0)");
    load(LW, 0x500, &s);                     // evicts LRU = 0x480
    check("0x500 miss evicts one way", s == 2);
    load(LW, 0x400, &s);
    check("0x400 (MRU) survived", s == 0);
    check_load(LH, 0x482, 0xFFFFBBBB, "lh 0x482 re-read from memory");
    check_load(LH, 0x480, 0x000012BB, "lh 0x480 re-read from memory");
    check_load(LB, 0x481, 0x00000012, "lb 0x481 write-through kept");

    printf("--- random sb/sh/sw/lb/lbu/lh/lhu/lw vs byte model ---\n");
    for (uint32_t a = 0; a < 4096; a += 4) { uint32_t v = rand(); store(SW, 0x1000 + a, v); ref_store(SW, a, v); }
    int bad = 0;
    const int lf[5] = {LB, LH, LW, LBU, LHU};
    for (int i = 0; i < 20000; i++) {
        uint32_t w = ((rand() % 4) ? rand() % 128 : rand() % 1024) * 4;
        if (rand() % 3 == 0) {
            int f3 = rand() % 3;
            uint32_t a = w + ((f3 == SB) ? rand() % 4 : (f3 == SH) ? (rand() % 2) * 2 : 0);
            uint32_t v = rand();
            store(f3, 0x1000 + a, v);
            ref_store(f3, a, v);
        } else {
            int f3 = lf[rand() % 5];
            uint32_t a = w + ((f3 == LB || f3 == LBU) ? rand() % 4 : (f3 == LH || f3 == LHU) ? (rand() % 2) * 2 : 0);
            uint32_t got = load(f3, 0x1000 + a), exp = ref_load(f3, a);
            if (got != exp) {
                if (bad < 5) printf("  mismatch f3=%d addr=%x got %08x exp %08x\n", f3, 0x1000 + a, got, exp);
                bad++;
            }
        }
    }
    check("random test", bad == 0);

    if (fails == 0) printf("\nALL TESTS PASSED\n");
    else printf("\n%d TESTS FAILED\n", fails);

    delete top;
    return fails != 0;
}
