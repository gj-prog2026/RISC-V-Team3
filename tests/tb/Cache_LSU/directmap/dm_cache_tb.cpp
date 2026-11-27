#include "Vdm_cache_tb_top.h"
#include "verilated.h"
#include "verilated_vcd_c.h"
#include <cstdio>
#include <cstdlib>
#include <cstdint>

Vdm_cache_tb_top* top;
VerilatedVcdC* tfp;
uint64_t t = 0;
int fails = 0;

uint32_t mem[1024];   // expected memory for random test

void tick() {
    top->clk = 0; top->eval(); tfp->dump(t++);
    top->clk = 1; top->eval(); tfp->dump(t++);
    top->clk = 0; top->eval();
}

// do a load/store, wait while stalled, return number of stall cycles
int access(int we, uint32_t addr, uint32_t data, int be, uint32_t* out) {
    top->MemRead = !we;
    top->MemWrite = we;
    top->Addr = addr;
    top->WriteData = data;
    top->ByteEn = be;
    top->eval();
    int n = 0;
    while (top->Stall) {
        tick();
        n++;
        if (n > 20) { printf("stuck stalling!\n"); exit(1); }
    }
    if (out) *out = top->ReadData;
    tick();
    top->MemRead = 0;
    top->MemWrite = 0;
    top->eval();
    return n;
}

int lw(uint32_t addr, uint32_t* out) { return access(0, addr, 0, 0, out); }
int sw(uint32_t addr, uint32_t data, int be = 0xF) { return access(1, addr, data, be, nullptr); }

void check(const char* name, bool ok) {
    printf("%s: %s\n", ok ? "PASS" : "FAIL", name);
    if (!ok) fails++;
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    top = new Vdm_cache_tb_top;
    Verilated::traceEverOn(true);
    tfp = new VerilatedVcdC;
    top->trace(tfp, 99);
    tfp->open("dm_cache.vcd");

    top->rst = 1; tick(); tick(); top->rst = 0;

    uint32_t A = 0x40;   // set 16
    uint32_t B = 0x140;  // also set 16, different tag
    uint32_t C = 0x80;
    uint32_t d;
    int s;

    check("no stall when idle", top->Stall == 0);

    // write miss -> goes to memory, shouldnt allocate
    s = sw(A, 0x11111111);
    check("write miss stalls 2", s == 2);
    s = lw(A, &d);
    check("read after write miss is a miss", s == 2);
    check("read miss data", d == 0x11111111);

    // now its in the cache
    s = lw(A, &d);
    check("read hit no stall", s == 0);
    check("read hit data", d == 0x11111111);

    // write hit, cache should update
    s = sw(A, 0xCAFEBABE);
    check("write hit stalls 2", s == 2);
    s = lw(A, &d);
    check("read after write hit", s == 0 && d == 0xCAFEBABE);

    // A and B same set, should kick each other out
    sw(B, 0x22222222);
    s = lw(B, &d);
    check("load B miss", s == 2 && d == 0x22222222);
    s = lw(A, &d);
    check("A evicted, memory has write-through value", s == 2 && d == 0xCAFEBABE);
    s = lw(B, &d);
    check("B evicted again", s == 2 && d == 0x22222222);

    // sb / sh on a hit
    lw(A, &d);
    sw(A, 0x0000AB00, 0b0010);
    lw(A, &d);
    check("sb byte 1", d == 0xCAFEABBE);
    sw(A, 0x12340000, 0b1100);
    lw(A, &d);
    check("sh upper half", d == 0x1234ABBE);
    lw(B, &d);          // kick A out
    s = lw(A, &d);
    check("byte writes reached memory", s == 2 && d == 0x1234ABBE);

    // sb on a miss
    sw(C, 0xFFFFFFFF);
    sw(C, 0x5A000000, 0b1000);
    s = lw(C, &d);
    check("sb on miss", s == 2 && d == 0x5AFFFFFF);

    // reset should clear valid bits
    top->rst = 1; tick(); top->rst = 0;
    s = lw(A, &d);
    check("miss after reset", s == 2 && d == 0x1234ABBE);

    // random loads/stores in first 4KB
    for (int i = 0; i < 1024; i++) {
        mem[i] = rand();
        sw(i * 4, mem[i]);
    }
    int bad = 0;
    for (int i = 0; i < 10000; i++) {
        int idx = rand() % 1024;
        if (rand() % 2) {
            lw(idx * 4, &d);
            if (d != mem[idx]) bad++;
        } else {
            uint32_t v = rand();
            sw(idx * 4, v);
            mem[idx] = v;
        }
    }
    check("random test", bad == 0);

    tfp->close();
    printf("\n%d failed\n", fails);
    delete top;
    return fails != 0;
}
