// Step 4: D-cache + I-cache (both tw4_data_cache) -> mem_arbiter -> sdram_ctrl -> SDRAM model
// both caches run at the same time, so their misses fight for the SDRAM
#include "Vtwo_cache_tb_top.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <map>

Vtwo_cache_tb_top *top;
int fails = 0;
long cyc = 0;
std::map<uint32_t, uint32_t> golden;
uint32_t gold(uint32_t a) { return golden.count(a & ~3u) ? golden[a & ~3u] : 0; }

struct Op { bool active = false; bool wr = false; uint32_t addr = 0, data = 0; int be = 0xF; };
Op D, I;
int d_done = 0, i_done = 0, d_stall_cycles = 0, i_stall_cycles = 0;

// one cycle: drive both caches, if a cache is not stalling its access finishes on this edge
void step() {
    top->d_addr = D.addr; top->d_wr_data = D.data; top->d_byte_en = D.be;
    top->d_rd_en = D.active && !D.wr; top->d_wr_en = D.active && D.wr;
    top->i_addr = I.addr; top->i_rd_en = I.active;
    top->clk = 0; top->eval();
    bool d_fin = D.active && !top->d_stall, i_fin = I.active && !top->i_stall;
    if (D.active && top->d_stall) d_stall_cycles++;
    if (I.active && top->i_stall) i_stall_cycles++;
    if (d_fin) {
        if (D.wr) {
            uint32_t old = gold(D.addr);
            for (int i = 0; i < 4; i++) if (D.be >> i & 1) old = (old & ~(0xFFu << 8*i)) | (D.data & (0xFFu << 8*i));
            golden[D.addr & ~3u] = old;
        } else if (top->d_rd_data != gold(D.addr)) {
            printf("FAIL D load %08x: got %08x expected %08x\n", D.addr, top->d_rd_data, gold(D.addr)); fails++;
        }
        d_done++;
    }
    if (i_fin) {
        if (top->i_rd_data != gold(I.addr)) {
            printf("FAIL I fetch %08x: got %08x expected %08x\n", I.addr, top->i_rd_data, gold(I.addr)); fails++;
        }
        i_done++;
    }
    top->clk = 1; top->eval();
    cyc++;
    if (d_fin) D.active = false;
    if (i_fin) I.active = false;
}

void finish() { int n = 0; while (D.active || I.active) { step(); if (++n > 5000) { printf("FAIL: stuck\n"); exit(1); } } }

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    top = new Vtwo_cache_tb_top;
    srand(3);
    top->rst = 1; step(); step(); top->rst = 0;
    while (!top->InitDone) step();
    for (int i = 0; i < 10; i++) step();

    const uint32_t CODE = 0x00010000, DATA = 0x00800000;   // code and data in different SDRAM rows

    // 1. put a "program" in SDRAM through the D-cache (like the boot ROM copy loop)
    for (uint32_t a = CODE; a < CODE + 0x800; a += 4) { D = {true, true, a, 0x00000013u | (a << 8)}; finish(); }
    printf("loaded 512 instruction words through the D-cache\n");

    // 2. both caches busy at the same time
    // I: walks the code like a program with loops and jumps
    // D: random loads/stores, sb/sh-style byte enables, addresses picked to hit the same sets (+0x80)
    uint32_t pc = CODE;
    long t0 = cyc;
    while (d_done < 4000 || i_done < 4000) {
        if (!I.active && i_done < 4000) {
            I = {true, false, pc};
            pc += 4;
            if (rand() % 12 == 0) pc = CODE + (rand() % 512) * 4u;       // "jump"
            if (pc >= CODE + 0x800) pc = CODE;
        }
        if (!D.active && d_done < 4000 + 512) {
            uint32_t a = DATA + (rand() % 8) * 0x80u + (rand() % 32) * 4u; // 8 tags x 32 words
            if (rand() % 3 == 0) {
                int be = (rand() % 3 == 0) ? (1 << (rand() % 4)) : (rand() % 3 == 0 ? 0x3 << (2 * (rand() % 2)) : 0xF);
                D = {true, true, a, (uint32_t)rand() ^ ((uint32_t)rand() << 16), be};
            } else D = {true, false, a};
        }
        step();
        if (cyc - t0 > 2000000) { printf("FAIL: too slow\n"); fails++; break; }
    }
    finish();
    printf("I fetches: %d, stall cycles %d | D accesses: %d, stall cycles %d | %ld cycles\n",
           i_done, i_stall_cycles, d_done, d_stall_cycles, cyc - t0);

    // 3. why fence.i needs an I-cache flush: change code through the D-cache
    uint32_t a = CODE + 0x40;
    I = {true, false, a}; finish();                 // I-cache now holds the old word
    D = {true, true, a, 0x0000006Fu}; finish();     // store a new instruction (SDRAM updated)
    I = {true, false, a};
    top->i_addr = a; top->i_rd_en = 1; top->clk = 0; top->eval();
    uint32_t seen = top->i_rd_data;
    bool hit = !top->i_stall;
    I.active = false; top->i_rd_en = 0;
    printf("after a store to code: I-cache %s %08x, SDRAM has %08x -> %s\n",
           hit ? "hits and returns" : "misses and fetches", seen, gold(a),
           seen == gold(a) ? "fresh" : "STALE, so fence.i must flush the I-cache");

    printf("SDRAM rule errors: %d, refreshes: %d\n", top->Errors, top->Refreshes);
    if (top->Errors) fails++;
    if (fails) printf("TWO-CACHE TB: %d FAILED\n", fails); else printf("TWO-CACHE TB: ALL PASSED\n");
    delete top;
    return fails ? 1 : 0;
}
