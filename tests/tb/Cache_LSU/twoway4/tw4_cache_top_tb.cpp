// Stage 2: whole tw4_cache_top (LSU + 2-way 4-word-block cache + memory)
// funct3: sb/lb = 0, sh/lh = 1, sw/lw = 2, lbu = 4, lhu = 5
// blocks are 16 bytes, set = addr[6:4], so +0x80 is the same set
#include "Vtw4_cache_top.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstdint>

Vtw4_cache_top *top;
int fails = 0;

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
    if (got == expected) printf("PASS %-32s = %08x\n", name, got);
    else { printf("FAIL %-32s = %08x, expected %08x\n", name, got, expected); fails++; }
}

void check(const char* name, bool ok) {
    printf("%s %s\n", ok ? "PASS" : "FAIL", name);
    if (!ok) fails++;
}

// byte array copy of what memory should hold, for the random test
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
    top = new Vtw4_cache_top;

    top->rst = 1; tick(); tick();
    top->rst = 0; tick();

    int s;

    printf("-- sw / lw across one block --\n");
    store(SW, 0x100, 0x11111111);
    store(SW, 0x104, 0x22222222);
    store(SW, 0x108, 0x33333333);
    store(SW, 0x10C, 0x44444444);
    load(LW, 0x108, &s);
    check("lw 0x108 misses (fetches the block)", s == MISS);
    load(LW, 0x10C, &s);
    check("lw 0x10C hits, same block", s == 0);
    check_load(LW, 0x100, 0x11111111, "lw 0x100 (word 0)");
    check_load(LW, 0x104, 0x22222222, "lw 0x104 (word 1)");
    check_load(LW, 0x10C, 0x44444444, "lw 0x10C (word 3)");

    printf("-- byte load that misses in the middle of a block --\n");
    store(SW, 0x208, 0x80FF7F01);
    check_load(LB,  0x20B, 0xFFFFFF80, "lb 0x20B miss (sign ext)");
    check_load(LBU, 0x20B, 0x00000080, "lbu 0x20B hit");
    check_load(LB,  0x20A, 0xFFFFFFFF, "lb 0x20A");
    check_load(LB,  0x208, 0x00000001, "lb 0x208");
    check_load(LH,  0x20A, 0xFFFF80FF, "lh 0x20A (sign ext)");
    check_load(LHU, 0x208, 0x00007F01, "lhu 0x208");

    printf("-- sb into each byte of a cached word --\n");
    store(SW, 0x304, 0);
    load(LW, 0x300);                          // bring the block in
    store(SB, 0x304, 0x11);
    store(SB, 0x305, 0x82);
    store(SB, 0x306, 0x7F);
    store(SB, 0x307, 0xFFFFFFF0);             // upper bits of rs2 should be ignored
    check_load(LW,  0x304, 0xF07F8211, "lw 0x304 after 4 sb");
    check_load(LB,  0x305, 0xFFFFFF82, "lb 0x305 (sign ext)");
    check_load(LBU, 0x305, 0x00000082, "lbu 0x305");
    check_load(LB,  0x306, 0x0000007F, "lb 0x306");
    check_load(LBU, 0x307, 0x000000F0, "lbu 0x307");

    printf("-- sh into both halves --\n");
    store(SH, 0x308, 0x8001);
    store(SH, 0x30A, 0xFFFF7FFE);
    check_load(LW,  0x308, 0x7FFE8001, "lw 0x308");
    check_load(LH,  0x308, 0xFFFF8001, "lh 0x308 (sign ext)");
    check_load(LHU, 0x308, 0x00008001, "lhu 0x308");
    check_load(LH,  0x30A, 0x00007FFE, "lh 0x30A");
    check_load(LW,  0x304, 0xF07F8211, "word next to it unchanged");

    printf("-- sub-word stores in both ways of one set --\n");
    // 0x400, 0x480, 0x500 are all set 0
    store(SW, 0x404, 0xAAAAAAAA);
    store(SW, 0x484, 0xBBBBBBBB);
    store(SW, 0x504, 0xCCCCCCCC);
    load(LW, 0x400);                          // way 0
    load(LW, 0x480);                          // way 1
    store(SB, 0x485, 0x12);                   // hit in way 1
    store(SH, 0x406, 0x3456);                 // hit in way 0
    check_load(LW,  0x404, 0x3456AAAA, "lw 0x404 (way 0)");
    check_load(LW,  0x484, 0xBBBB12BB, "lw 0x484 (way 1)");
    check_load(LBU, 0x485, 0x00000012, "lbu 0x485");
    check_load(LHU, 0x406, 0x00003456, "lhu 0x406");
    // last touch was lhu 0x406, so the 0x480 block is LRU now
    load(LW, 0x500, &s);
    check("0x500 misses", s == MISS);
    load(LW, 0x404, &s);
    check("0x400 block survived", s == 0);
    load(LB, 0x485, &s);
    check("0x480 block evicted", s == MISS);
    check_load(LW, 0x484, 0xBBBB12BB, "sb went through to memory");

    printf("-- random mix of loads and stores vs byte model --\n");
    for (uint32_t a = 0; a < 4096; a += 4) { uint32_t v = rand(); store(SW, 0x1000 + a, v); ref_store(SW, a, v); }
    int bad = 0;
    const int lf[5] = {LB, LH, LW, LBU, LHU};
    for (int i = 0; i < 10000; i++) {
        // mostly the first 512 bytes so there are lots of hits and conflicts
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
