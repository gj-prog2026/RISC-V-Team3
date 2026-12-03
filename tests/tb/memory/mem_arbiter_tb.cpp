// Step 3: mem_arbiter + sdram_ctrl + SDRAM model
// the testbench plays three masters: D-cache (read/write), I-cache (read), walker (read)
// each master holds its request until it sees its own Ready, like the caches do
#include "Vmem_system_tb_top.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <map>
#include <vector>
#include <string>

Vmem_system_tb_top *top;
int fails = 0;
long cyc = 0;
std::map<uint32_t, uint32_t> golden;
std::vector<char> order;                     // which master finished, in order

struct Op { bool active = false; bool wr = false; uint32_t addr = 0, data = 0; int be = 0xF; long start = 0; };
Op D, I, P;

uint32_t gold(uint32_t a) { return golden.count(a & ~3u) ? golden[a & ~3u] : 0; }

void drive() {
    top->DReq = D.active; top->DWr = D.wr; top->DAddr = D.addr; top->DWData = D.data; top->DByteEn = D.be;
    top->IReq = I.active; top->IAddr = I.addr;
    top->PReq = P.active; top->PAddr = P.addr;
}

// one clock, then look at the Ready lines
void tick() {
    drive();
    top->clk = 0; top->eval();
    top->clk = 1; top->eval();
    cyc++;
    int readies = top->DReady + top->IReady + top->PReady;
    if (readies > 1) { printf("FAIL: %d Ready lines high at once\n", readies); fails++; }
    if (top->DReady) {
        if (!D.active) { printf("FAIL: DReady with no request\n"); fails++; }
        if (D.wr) {
            uint32_t old = gold(D.addr);
            for (int i = 0; i < 4; i++) if (D.be >> i & 1) old = (old & ~(0xFFu << 8*i)) | (D.data & (0xFFu << 8*i));
            golden[D.addr & ~3u] = old;
        } else if (top->RData != gold(D.addr)) {
            printf("FAIL D read %08x: got %08x expected %08x\n", D.addr, top->RData, gold(D.addr)); fails++;
        }
        D.active = false; order.push_back('D');
    }
    if (top->IReady) {
        if (top->RData != gold(I.addr)) { printf("FAIL I read %08x: got %08x expected %08x\n", I.addr, top->RData, gold(I.addr)); fails++; }
        I.active = false; order.push_back('I');
    }
    if (top->PReady) {
        if (top->RData != gold(P.addr)) { printf("FAIL P read %08x: got %08x expected %08x\n", P.addr, top->RData, gold(P.addr)); fails++; }
        P.active = false; order.push_back('P');
    }
}

void run_until_idle() {
    int n = 0;
    while (D.active || I.active || P.active) { tick(); if (++n > 5000) { printf("FAIL: stuck\n"); exit(1); } }
}

void dwrite(uint32_t a, uint32_t d) { D = {true, true, a, d, 0xF, cyc}; run_until_idle(); }

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    top = new Vmem_system_tb_top;
    srand(7);
    top->rst = 1; tick(); tick(); top->rst = 0;
    while (!top->InitDone) tick();
    for (int i = 0; i < 10; i++) tick();

    // fill a code region (for I) and a page-table region (for P) through the D port
    for (uint32_t a = 0x00100000; a < 0x00100400; a += 4) dwrite(a, 0x13000000 | a);     // "instructions"
    for (uint32_t a = 0x00200000; a < 0x00200400; a += 4) dwrite(a, 0x20000001 | (a << 4)); // "PTEs"

    // 1. priority: all three ask in the same cycle -> D, then I, then P
    order.clear();
    D = {true, false, 0x00100010, 0, 0xF, cyc};
    I = {true, false, 0x00100020, 0, 0xF, cyc};
    P = {true, false, 0x00200030, 0, 0xF, cyc};
    run_until_idle();
    std::string o(order.begin(), order.end());
    printf("same-cycle order: %s (expect DIP)\n", o.c_str());
    if (o != "DIP") { printf("FAIL priority\n"); fails++; }

    // 2. lock: I starts alone, D arrives 1 cycle later, I must finish first with the right data
    order.clear();
    for (int i = 0; i < 3; i++) tick();     // let the arbiter go idle first (it is busy during a Ready cycle)
    I = {true, false, 0x00100040, 0, 0xF, cyc};
    tick();
    D = {true, true, 0x00100044, 0xCAFEF00D, 0xF, cyc};    // a write right next to I's word
    run_until_idle();
    o = std::string(order.begin(), order.end());
    printf("I first, D one cycle later: %s (expect ID)\n", o.c_str());
    if (o != "ID") { printf("FAIL lock\n"); fails++; }

    // 3. how long can I wait? D does 20 accesses back to back
    I = {true, false, 0x00100000, 0, 0xF, cyc};
    long i_start = cyc;
    int d_done = 0, i_wait = -1;
    D = {true, false, 0x00300000, 0, 0xF, cyc};
    // D asks first in the same cycle, so it wins; afterwards it re-asks every time
    while (I.active || d_done < 20) {
        bool d_was = D.active;
        tick();
        if (d_was && !D.active) { d_done++; if (d_done < 20) D = {true, false, 0x00300000 + 4u * d_done, 0, 0xF, cyc}; }
        if (!I.active && i_wait < 0) i_wait = cyc - i_start;
        if (cyc - i_start > 5000) break;
    }
    printf("I-cache waited %d cycles while D-cache did back-to-back accesses (fixed priority)\n", i_wait);
    run_until_idle();

    // 4. random stress: all three masters, random gaps, 6000 requests
    int done[3] = {0, 0, 0}, issued = 0;
    while (issued < 6000) {
        if (!D.active && rand() % 3 == 0) {
            uint32_t a = 0x00300000u + (rand() % 256) * 4u;
            if (rand() % 2) D = {true, true, a, (uint32_t)rand(), (rand() % 4 == 0) ? 1 + rand() % 15 : 0xF, cyc};
            else            D = {true, false, a, 0, 0xF, cyc};
            issued++; done[0]++;
        }
        if (!I.active && rand() % 2 == 0) { I = {true, false, 0x00100000u + (rand() % 256) * 4u, 0, 0xF, cyc}; issued++; done[1]++; }
        if (!P.active && rand() % 5 == 0) { P = {true, false, 0x00200000u + (rand() % 256) * 4u, 0, 0xF, cyc}; issued++; done[2]++; }
        tick();
    }
    run_until_idle();
    printf("random: D %d, I %d, P %d requests\n", done[0], done[1], done[2]);

    printf("SDRAM rule errors: %d, refreshes: %d\n", top->Errors, top->Refreshes);
    if (top->Errors) fails++;
    if (fails) printf("ARBITER TB: %d FAILED\n", fails); else printf("ARBITER TB: ALL PASSED\n");
    delete top;
    return fails ? 1 : 0;
}
