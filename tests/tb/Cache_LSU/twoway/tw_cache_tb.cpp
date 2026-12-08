// Testbench for the 2-way set-associative cache + main memory (no LSU)
// address split: tag = addr[31:7], set = addr[6:2], so 0x000, 0x080, 0x100
// all land in set 0 with different tags.
#include "Vtw_cache_tb_top.h"
#include "verilated.h"
#include "verilated_vcd_c.h"
#include <cstdio>
#include <cstdlib>
#include <cstdint>

Vtw_cache_tb_top* top;
VerilatedVcdC* tfp;
uint64_t t = 0;
int fails = 0, tests = 0;

const int MISS = 2;   // stall cycles for a read miss / any store
const int HIT  = 0;   // stall cycles for a read hit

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
    if (out) *out = top->ReadData;   // data is valid in the cycle stall drops
    tick();
    top->MemRead = 0;
    top->MemWrite = 0;
    top->eval();
    return n;
}

int lw(uint32_t addr, uint32_t* out) { return access(0, addr, 0, 0, out); }
int sw(uint32_t addr, uint32_t data, int be = 0xF) { return access(1, addr, data, be, nullptr); }

void check(const char* name, bool ok) {
    tests++;
    printf("%s: %s\n", ok ? "PASS" : "FAIL", name);
    if (!ok) fails++;
}


int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    top = new Vtw_cache_tb_top;
    Verilated::traceEverOn(true);
    tfp = new VerilatedVcdC;
    top->trace(tfp, 99);
    tfp->open("tw_cache.vcd");

    top->rst = 1; tick(); tick(); top->rst = 0;

    uint32_t d;
    int s;

    printf("--- stall ---\n");
    top->MemRead = 1; top->Addr = 0x000; top->eval();
    check("stall goes high in the same cycle as a read miss", top->Stall == 1);
    top->MemRead = 0; top->eval();

    // put some data in memory. stores are write-through, no allocate
    sw(0x000, 0xAAAA0000);
    sw(0x080, 0xBBBB0080);
    sw(0x100, 0xCCCC0100);

    printf("--- store miss, no write-allocate ---\n");
    s = sw(0x200, 0x22222222);
    check("store miss stalls 2 (write-through)", s == MISS);
    s = lw(0x200, &d);
    check("load after it is still a miss, memory has the data", s == MISS && d == 0x22222222);

    printf("--- cold miss then hit ---\n");
    s = lw(0x000, &d);
    check("cold miss 0x000 stalls 2, data correct", s == MISS && d == 0xAAAA0000);
    s = lw(0x000, &d);
    check("second load 0x000 hits", s == HIT && d == 0xAAAA0000);

    printf("--- two tags in one set, LRU eviction ---\n");
    s = lw(0x080, &d);
    check("0x080 (same set) misses into the other way", s == MISS && d == 0xBBBB0080);
    s = lw(0x000, &d);
    check("0x000 still hits (both ways kept)", s == HIT && d == 0xAAAA0000);
    s = lw(0x100, &d);                    // 0x080 is LRU now
    check("0x100 misses (third tag)", s == MISS && d == 0xCCCC0100);
    s = lw(0x000, &d);
    check("0x000 survived (most recent)", s == HIT);
    s = lw(0x080, &d);
    check("0x080 was evicted (LRU)", s == MISS && d == 0xBBBB0080);

    printf("--- store hits with byte enables, in both ways ---\n");
    // set 5: 0x014, 0x094 and 0x114
    sw(0x014, 0x11223344);
    sw(0x094, 0x55667788);
    sw(0x114, 0x99AABBCC);
    lw(0x014, &d);                        // -> way 0
    lw(0x094, &d);                        // -> way 1
    sw(0x094, 0x00EE0000, 0b0100);        // sb byte 2, hit in way 1
    s = lw(0x094, &d);
    check("sb hit in way 1 changes only byte 2", s == HIT && d == 0x55EE7788);
    s = lw(0x014, &d);
    check("way 0 untouched by the way 1 store", s == HIT && d == 0x11223344);
    sw(0x014, 0x0000BEEF, 0b0011);        // sh low half, hit in way 0
    s = lw(0x014, &d);
    check("sh hit in way 0 changes only the low half", s == HIT && d == 0x1122BEEF);
    lw(0x094, &d);                        // 0x014 is LRU now...
    sw(0x014, 0x00000001, 0b0001);        // ...until this store hit touches it
    s = lw(0x114, &d);
    check("store hit updates LRU (0x114 evicts 0x094)", s == MISS && d == 0x99AABBCC);
    s = lw(0x094, &d);
    check("evicted 0x094 still has its sb in memory", s == MISS && d == 0x55EE7788);

    printf("--- store miss leaves the set alone ---\n");
    sw(0x194, 0x12345678);                // set 5 holds 0x094 and 0x114
    bool both = (lw(0x094, &d) == HIT) && (lw(0x114, &d) == HIT);
    check("both ways still hit after a store miss", both);

    printf("--- reset ---\n");
    top->rst = 1; tick(); top->rst = 0; top->eval();
    s = lw(0x094, &d);
    check("miss after reset (valid bits cleared)", s == MISS && d == 0x55EE7788);

    tfp->close();
    printf("\n%d of %d failed\n", fails, tests);
    delete top;
    return fails != 0;
}
