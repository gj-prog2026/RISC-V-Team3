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
int fails = 0;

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
    printf("%s: %s\n", ok ? "PASS" : "FAIL", name);
    if (!ok) fails++;
}

// ---------- reference model of a 2-way LRU cache, for the random test ----------
struct Model {
    bool valid[32][2];
    uint32_t tag[32][2];
    int lru[32];               // which way gets evicted next
    void reset() {
        for (int s = 0; s < 32; s++) { valid[s][0] = valid[s][1] = false; lru[s] = 0; }
    }
    // returns true on hit, updates LRU / fills like the hardware should
    bool read(uint32_t addr) {
        int s = (addr >> 2) & 31; uint32_t tg = addr >> 7;
        for (int w = 0; w < 2; w++)
            if (valid[s][w] && tag[s][w] == tg) { lru[s] = !w; return true; }
        int v = lru[s];
        valid[s][v] = true; tag[s][v] = tg; lru[s] = !v;
        return false;
    }
    void write(uint32_t addr) {   // write-through, no allocate
        int s = (addr >> 2) & 31; uint32_t tg = addr >> 7;
        for (int w = 0; w < 2; w++)
            if (valid[s][w] && tag[s][w] == tg) { lru[s] = !w; return; }
    }
} model;

uint32_t mem[2048];   // expected memory contents (first 8KB)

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

    printf("--- stall behaviour ---\n");
    check("no stall when idle", top->Stall == 0);
    top->MemRead = 1; top->Addr = 0x000; top->eval();
    check("stall goes high in the same cycle as a read miss", top->Stall == 1);
    top->MemRead = 0; top->eval();
    check("stall drops when rd_en drops", top->Stall == 0);
    top->MemWrite = 1; top->eval();
    check("stall goes high in the same cycle as a store", top->Stall == 1);
    top->MemWrite = 0; top->eval();

    // put some data in memory. stores are write-through, no allocate
    sw(0x000, 0xAAAA0000);
    sw(0x080, 0xBBBB0080);
    sw(0x100, 0xCCCC0100);

    printf("--- store miss, no write-allocate ---\n");
    s = sw(0x200, 0x22222222);
    check("store miss stalls 2", s == MISS);
    s = lw(0x200, &d);
    check("load after store miss is still a miss (not allocated)", s == MISS);
    check("  ...and memory got the store", d == 0x22222222);

    printf("--- cold miss then hit ---\n");
    s = lw(0x000, &d);
    check("cold miss 0x000 stalls 2", s == MISS);
    check("  miss data correct (forwarded from memory)", d == 0xAAAA0000);
    s = lw(0x000, &d);
    check("second load 0x000 hits, no stall", s == HIT);
    check("  hit data correct", d == 0xAAAA0000);

    printf("--- two tags in the same set stay cached ---\n");
    s = lw(0x080, &d);
    check("0x080 (same set 0) misses", s == MISS && d == 0xBBBB0080);
    s = lw(0x000, &d);
    check("0x000 still hits (way 0 kept)", s == HIT && d == 0xAAAA0000);
    s = lw(0x080, &d);
    check("0x080 also hits (way 1 kept)", s == HIT && d == 0xBBBB0080);

    printf("--- LRU eviction ---\n");
    // last used: 0x080. touch 0x000 so 0x080 becomes least recently used
    lw(0x000, &d);
    s = lw(0x100, &d);
    check("0x100 misses (third tag in set 0)", s == MISS && d == 0xCCCC0100);
    s = lw(0x000, &d);
    check("0x000 survived (it was most recent)", s == HIT && d == 0xAAAA0000);
    s = lw(0x100, &d);
    check("0x100 is cached now", s == HIT && d == 0xCCCC0100);
    s = lw(0x080, &d);
    check("0x080 was evicted -> miss", s == MISS && d == 0xBBBB0080);
    // 0x100 was used before 0x000, but after the 0x080 fill the order is
    // 0x080 (newest), then whichever of 0x000/0x100 was touched last -> 0x100
    s = lw(0x100, &d);
    check("0x100 still cached (0x000 was LRU, got evicted)", s == HIT);
    s = lw(0x000, &d);
    check("0x000 evicted by 0x080", s == MISS && d == 0xAAAA0000);

    printf("--- store hits with byte enables, in both ways ---\n");
    // set 5: 0x014 and 0x094 (and 0x114 for eviction)
    sw(0x014, 0x11223344);
    sw(0x094, 0x55667788);
    sw(0x114, 0x99AABBCC);
    lw(0x014, &d);       // -> way 0
    lw(0x094, &d);       // -> way 1
    s = sw(0x094, 0x00EE0000, 0b0100);    // sb byte 2, hit in way 1
    check("store hit (way 1) stalls 2 (write-through)", s == MISS);
    s = lw(0x094, &d);
    check("sb byte 2 in way 1", s == HIT && d == 0x55EE7788);
    s = lw(0x014, &d);
    check("way 0 untouched by way 1 store", s == HIT && d == 0x11223344);
    s = sw(0x014, 0x0000BEEF, 0b0011);    // sh low half, hit in way 0
    s = lw(0x014, &d);
    check("sh low half in way 0", s == HIT && d == 0x1122BEEF);
    s = sw(0x014, 0xF0000000, 0b1000);    // sb byte 3, way 0
    s = lw(0x014, &d);
    check("sb byte 3 in way 0", s == HIT && d == 0xF022BEEF);
    s = lw(0x094, &d);
    check("way 1 untouched by way 0 store", s == HIT && d == 0x55EE7788);
    // store hit should also update LRU: last touch was 0x094 load, now store 0x014
    sw(0x014, 0x00000001, 0b0001);        // touch way 0 via a store
    s = lw(0x114, &d);                    // should evict 0x094 (way 1)
    check("store hit updates LRU (0x114 evicts 0x094)", s == MISS && d == 0x99AABBCC);
    s = lw(0x014, &d);
    check("0x014 still cached after its store", s == HIT && d == 0xF022BE01);
    s = lw(0x094, &d);
    check("0x094 re-read from memory has byte-store (write-through)", s == MISS && d == 0x55EE7788);

    printf("--- store miss doesn't disturb the set ---\n");
    // set 5 now holds 0x014 and 0x094
    sw(0x194, 0x12345678);
    s = lw(0x014, &d);
    check("0x014 still hits after store miss to same set", s == HIT);
    s = lw(0x094, &d);
    check("0x094 still hits after store miss to same set", s == HIT);

    printf("--- reset ---\n");
    top->rst = 1; tick(); top->rst = 0; top->eval();
    s = lw(0x014, &d);
    check("miss after reset (valid bits cleared)", s == MISS && d == 0xF022BE01);

    printf("--- random test vs. reference model ---\n");
    top->rst = 1; tick(); top->rst = 0; top->eval();
    model.reset();
    for (int i = 0; i < 2048; i++) { mem[i] = rand(); sw(i * 4, mem[i]); }
    int bad_data = 0, bad_timing = 0;
    for (int i = 0; i < 20000; i++) {
        // mostly a small range so we get lots of hits and conflicts
        int idx = (rand() % 4) ? rand() % 256 : rand() % 2048;
        uint32_t a = idx * 4;
        if (rand() % 3) {
            bool exp_hit = model.read(a);
            s = lw(a, &d);
            if (d != mem[idx]) bad_data++;
            if (s != (exp_hit ? HIT : MISS)) bad_timing++;
        } else {
            int be = (rand() % 15) + 1;
            uint32_t v = rand();
            for (int b = 0; b < 4; b++)
                if (be & (1 << b)) mem[idx] = (mem[idx] & ~(0xFFu << (8*b))) | (v & (0xFFu << (8*b)));
            model.write(a);
            s = sw(a, v, be);
            if (s != MISS) bad_timing++;
        }
    }
    printf("  data mismatches: %d, hit/miss mismatches: %d\n", bad_data, bad_timing);
    check("random data", bad_data == 0);
    check("random hit/miss matches 2-way LRU model", bad_timing == 0);

    tfp->close();
    printf("\n%d failed\n", fails);
    delete top;
    return fails != 0;
}
