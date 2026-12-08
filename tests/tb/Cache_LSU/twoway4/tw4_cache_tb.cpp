// Testbench for the 2-way cache with 4-word blocks + main memory (no LSU)
// address: tag = addr[31:7], set = addr[6:4], word = addr[3:2]
// so one block is 16 bytes (0x000-0x00C), the next set starts at 0x010,
// and 0x000 / 0x080 / 0x100 are all set 0 with different tags.
#include "Vtw4_cache_tb_top.h"
#include "verilated.h"
#include "verilated_vcd_c.h"
#include <cstdio>
#include <cstdlib>
#include <cstdint>

Vtw4_cache_tb_top* top;
VerilatedVcdC* tfp;
uint64_t t = 0;
int fails = 0, tests = 0;

// read miss: 1 cycle in IDLE + 4 words x 2 cycles each (memory takes 2 per word)
const int MISS  = 9;
const int STORE = 2;  // every store goes to memory (write-through)
const int HIT   = 0;

void tick() {
    top->clk = 0; top->eval(); tfp->dump(t++);
    top->clk = 1; top->eval(); tfp->dump(t++);
    top->clk = 0; top->eval();
}

// do one load or store, clock until stall drops, return the stall count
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
        if (n > 30) { printf("stuck stalling at %x!\n", addr); exit(1); }
    }
    if (out) *out = top->ReadData;   // grab data in the cycle stall goes low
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

// load and compare both the stall count and the data
void check_lw(const char* name, uint32_t addr, int exp_stall, uint32_t exp) {
    uint32_t d;
    int s = lw(addr, &d);
    bool ok = (s == exp_stall) && (d == exp);
    tests++;
    if (ok) printf("PASS: %s\n", name);
    else {
        printf("FAIL: %s (got %08x with %d stalls, wanted %08x with %d)\n", name, d, s, exp, exp_stall);
        fails++;
    }
}

// fill a whole block in memory, word i = base_val + i
void fill_block(uint32_t addr, uint32_t base_val) {
    for (int i = 0; i < 4; i++) sw(addr + 4 * i, base_val + i);
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    top = new Vtw4_cache_tb_top;
    Verilated::traceEverOn(true);
    tfp = new VerilatedVcdC;
    top->trace(tfp, 99);
    tfp->open("tw4_cache.vcd");

    top->rst = 1; tick(); tick(); top->rst = 0; top->eval();

    // put known values in memory first. stores don't allocate so the cache stays empty
    fill_block(0x000, 0xA0000000);
    fill_block(0x010, 0xB0000000);
    fill_block(0x080, 0xC0000000);
    fill_block(0x100, 0xD0000000);
    fill_block(0x020, 0x20000000);
    fill_block(0x0A0, 0x2A000000);
    fill_block(0x120, 0x12000000);
    fill_block(0x180, 0xE0000000);

    printf("-- one miss brings in the whole block --\n");
    check_lw("lw 0x004 cold miss", 0x004, MISS, 0xA0000001);
    check_lw("lw 0x00C hits (same block)", 0x00C, HIT, 0xA0000003);
    check_lw("lw 0x018 misses (set 1)", 0x018, MISS, 0xB0000002);
    check_lw("set 0 block still there", 0x008, HIT, 0xA0000002);

    printf("-- two tags in one set, LRU eviction --\n");
    check_lw("lw 0x080 misses (2nd tag, other way)", 0x080, MISS, 0xC0000000);
    check_lw("0x000 block still hits", 0x000, HIT, 0xA0000000);
    lw(0x084, nullptr);                       // touch 0x080, so 0x000 is LRU
    check_lw("lw 0x104 misses (3rd tag)", 0x104, MISS, 0xD0000001);
    check_lw("0x080 block kept", 0x088, HIT, 0xC0000002);
    check_lw("0x000 block (LRU) evicted", 0x00C, MISS, 0xA0000003);

    printf("-- a hit changes which way gets evicted --\n");
    lw(0x020, nullptr);                       // set 2: 0x020 first,
    lw(0x0A0, nullptr);                       // then 0x0A0, so 0x020 is LRU
    check_lw("lw 0x028 hit (0x0A0 now LRU)", 0x028, HIT, 0x20000002);
    check_lw("lw 0x124 misses", 0x124, MISS, 0x12000001);
    check_lw("0x0A0 evicted instead of 0x020", 0x0A4, MISS, 0x2A000001);

    printf("-- store hit (write-through) --\n");
    int s = sw(0x008, 0x12345678);
    check("store hit takes 2 cycles", s == STORE);
    check_lw("lw 0x008 sees new value, still a hit", 0x008, HIT, 0x12345678);
    sw(0x001, 0x00007700, 0b0010);            // sb into byte 1 of word 0
    check_lw("sb only changes its own byte", 0x000, HIT, 0xA0007700);
    lw(0x080, nullptr);                       // make 0x000 LRU,
    lw(0x180, nullptr);                       // then evict it
    check_lw("store is in memory after eviction", 0x008, MISS, 0x12345678);

    printf("-- store miss does not allocate --\n");
    s = sw(0x064, 0xCAFEF00D);
    check("store miss takes 2 cycles", s == STORE);
    check_lw("lw 0x064 is still a miss", 0x064, MISS, 0xCAFEF00D);

    printf("-- reset clears the cache --\n");
    top->rst = 1; tick(); top->rst = 0; top->eval();
    check_lw("lw 0x008 misses after reset", 0x008, MISS, 0x12345678);

    tfp->close();
    printf("\n%d of %d failed\n", fails, tests);
    delete top;
    return fails != 0;
}
