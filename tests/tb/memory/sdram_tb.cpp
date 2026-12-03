// Step 2: sdram_ctrl on its own, against the SDRAM model
// the testbench is the CPU side: hold MemReq until MemReady, like the caches do
#include "Vsdram_tb_top.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <map>

Vsdram_tb_top *top;
int fails = 0;
long cycles = 0;
std::map<uint32_t, uint32_t> golden;   // word address -> value

void tick() {
    top->clk = 0; top->eval();
    top->clk = 1; top->eval();
    cycles++;
}

// one access, returns how many cycles until MemReady
int access(bool wr, uint32_t addr, uint32_t wdata, int be, uint32_t *rdata) {
    top->MemReq = 1; top->MemWr = wr; top->MemAddr = addr;
    top->MemWData = wdata; top->MemByteEn = be;
    int n = 0;
    while (true) {
        tick(); n++;
        if (top->MemReady) break;
        if (n > 100) { printf("FAIL: no MemReady for addr %08x\n", addr); exit(1); }
    }
    if (rdata) *rdata = top->MemRData;
    top->MemReq = 0;
    tick();                                  // one idle cycle, like a cache going back to IDLE
    return n;
}

uint32_t merge(uint32_t old, uint32_t d, int be) {
    for (int i = 0; i < 4; i++)
        if (be >> i & 1) old = (old & ~(0xFFu << 8*i)) | (d & (0xFFu << 8*i));
    return old;
}

int wr(uint32_t a, uint32_t d, int be = 0xF) {
    golden[a & ~3u] = merge(golden.count(a & ~3u) ? golden[a & ~3u] : 0, d, be);
    return access(true, a, d, be, nullptr);
}

void check(uint32_t a, const char *name) {
    uint32_t got;
    access(false, a, 0, 0xF, &got);
    uint32_t exp = golden.count(a & ~3u) ? golden[a & ~3u] : 0;
    if (got != exp) { printf("FAIL %s: addr %08x got %08x expected %08x\n", name, a, got, exp); fails++; }
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    top = new Vsdram_tb_top;
    srand(1);

    top->rst = 1; tick(); tick(); top->rst = 0;

    // 1. init sequence
    int n = 0;
    while (!top->InitDone) { tick(); if (++n > 200000) { printf("FAIL: init never finished\n"); return 1; } }
    printf("init done after %d cycles, %d refreshes\n", n, top->Refreshes);
    for (int i = 0; i < 10; i++) tick();

    // 2. simple word write then read, and timing of one access
    int wcyc = wr(0x00000100, 0xDEADBEEF);
    uint32_t got;
    for (int i = 0; i < 5; i++) tick();     // let the write recovery finish, so we time just the read
    int rcyc = access(false, 0x00000100, 0, 0xF, &got);
    printf("write took %d cycles, read took %d cycles\n", wcyc, rcyc);
    if (got != 0xDEADBEEF) { printf("FAIL basic: got %08x\n", got); fails++; }

    // 3. byte enables (sb / sh land as masked word writes)
    wr(0x00000200, 0x11223344);
    wr(0x00000200, 0x000000AA, 0x1);        // sb to byte 0
    wr(0x00000200, 0xBB000000, 0x8);        // sb to byte 3
    wr(0x00000200, 0x00CC0000, 0x4);        // sb to byte 2
    check(0x00000200, "byte enables");      // expect BBCC33AA
    wr(0x00000204, 0xFFFFFFFF);
    wr(0x00000204, 0x00001234, 0x3);        // sh low half
    check(0x00000204, "halfword low");
    wr(0x00000204, 0x56780000, 0xC);        // sh high half
    check(0x00000204, "halfword high");

    // 4. every bank, rows and columns at the edges of the address map
    uint32_t edge_addrs[] = {
        0x00000000, 0x000007FC,             // first and last column of row 0, bank 0
        0x00000800,                          // row 1
        0x00FFF800, 0x00FFFFFC,             // last row of bank 0
        0x01000000, 0x02000000, 0x03000000, // banks 1, 2, 3
        0x03FFFFFC                           // very last word of 64 MB
    };
    for (uint32_t a : edge_addrs) wr(a, a ^ 0xA5A5A5A5);
    for (uint32_t a : edge_addrs) check(a, "address map");

    // 5. random mix, 3000 accesses over 64 MB with some hot spots
    for (int i = 0; i < 3000; i++) {
        uint32_t a = (rand() % 4 == 0) ? (rand() % 64) * 4 : (rand() & 0x03FFFFFC);
        if (rand() % 2) wr(a, rand() ^ (rand() << 16), (rand() % 3 == 0) ? (1 + rand() % 15) : 0xF);
        else            check(a, "random");
    }

    // 6. sit idle for 100 us: refresh must keep happening on its own
    int r0 = top->Refreshes;
    for (int i = 0; i < 100000 / 20 * 2; i++) tick();
    printf("refreshes while idle: %d\n", top->Refreshes - r0);
    if (top->Refreshes - r0 < 10) { printf("FAIL: not refreshing\n"); fails++; }
    check(0x00000200, "after idle");        // data still there

    printf("SDRAM rule errors: %d\n", top->Errors);
    if (top->Errors) fails++;
    if (fails) printf("SDRAM TB: %d FAILED\n", fails); else printf("SDRAM TB: ALL PASSED\n");
    delete top;
    return fails ? 1 : 0;
}
