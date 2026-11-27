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
int fails = 0;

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
    printf("%s: %s\n", ok ? "PASS" : "FAIL", name);
    if (!ok) fails++;
}

// load and compare both the stall count and the data
void check_lw(const char* name, uint32_t addr, int exp_stall, uint32_t exp) {
    uint32_t d;
    int s = lw(addr, &d);
    bool ok = (s == exp_stall) && (d == exp);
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

    printf("-- cold miss, then the rest of the block hits --\n");
    check_lw("lw 0x004 cold miss", 0x004, MISS, 0xA0000001);
    check_lw("lw 0x000 hit (word 0)", 0x000, HIT, 0xA0000000);
    check_lw("lw 0x004 hit (word 1)", 0x004, HIT, 0xA0000001);
    check_lw("lw 0x008 hit (word 2)", 0x008, HIT, 0xA0000002);
    check_lw("lw 0x00C hit (word 3)", 0x00C, HIT, 0xA0000003);

    printf("-- different set --\n");
    check_lw("lw 0x018 misses (set 1)", 0x018, MISS, 0xB0000002);
    check_lw("lw 0x01C hits", 0x01C, HIT, 0xB0000003);
    check_lw("set 0 block still there", 0x008, HIT, 0xA0000002);

    printf("-- two tags in set 0 --\n");
    check_lw("lw 0x080 misses (2nd tag)", 0x080, MISS, 0xC0000000);
    check_lw("lw 0x08C hits", 0x08C, HIT, 0xC0000003);
    check_lw("0x000 block still hits", 0x000, HIT, 0xA0000000);
    check_lw("0x084 block still hits", 0x084, HIT, 0xC0000001);

    printf("-- third tag evicts the LRU way --\n");
    // last touched was 0x080's block, so 0x000's block is LRU
    check_lw("lw 0x104 misses (3rd tag)", 0x104, MISS, 0xD0000001);
    check_lw("0x080 block kept", 0x088, HIT, 0xC0000002);
    check_lw("0x100 block now cached", 0x10C, HIT, 0xD0000003);
    check_lw("0x000 block was evicted", 0x00C, MISS, 0xA0000003);

    printf("-- hit changes which way gets evicted --\n");
    // set 2: 0x020 goes in first, 0x0A0 second, so 0x020 would be the victim
    lw(0x020, nullptr);
    lw(0x0A0, nullptr);
    // touch 0x020's block on a different word, now 0x0A0 is LRU
    check_lw("lw 0x028 hit", 0x028, HIT, 0x20000002);
    check_lw("lw 0x124 misses", 0x124, MISS, 0x12000001);
    check_lw("0x020 kept because of the hit", 0x020, HIT, 0x20000000);
    check_lw("0x0A0 got evicted instead", 0x0A4, MISS, 0x2A000001);

    printf("-- store hit then reload --\n");
    // set 0 now has 0x000 and 0x100 blocks (0x080 was evicted by the 0x00C reload)
    check_lw("0x000 block cached", 0x004, HIT, 0xA0000001);
    int s = sw(0x008, 0x12345678);
    check("store hit takes 2 cycles (write-through)", s == STORE);
    check_lw("lw 0x008 sees new value, still a hit", 0x008, HIT, 0x12345678);
    check_lw("neighbour word 0x004 unchanged", 0x004, HIT, 0xA0000001);
    check_lw("neighbour word 0x00C unchanged", 0x00C, HIT, 0xA0000003);
    sw(0x10C, 0x0000BEEF, 0b0011);           // half store into the other way
    check_lw("sh into way holding 0x100", 0x10C, HIT, 0xD000BEEF);
    sw(0x001, 0x00007700, 0b0010);           // byte 1 of word 0
    check_lw("sb byte 1 of 0x000", 0x000, HIT, 0xA0007700);
    // push 0x000 and 0x100 out, then read back from memory
    lw(0x080, nullptr);
    lw(0x180, nullptr);
    check_lw("0x008 from memory after eviction", 0x008, MISS, 0x12345678);
    check_lw("0x000 from memory after eviction", 0x000, HIT, 0xA0007700);
    check_lw("0x10C from memory after eviction", 0x10C, MISS, 0xD000BEEF);

    printf("-- store miss does not allocate --\n");
    s = sw(0x064, 0xCAFEF00D);
    check("store miss takes 2 cycles", s == STORE);
    check_lw("lw 0x064 is still a miss", 0x064, MISS, 0xCAFEF00D);
    check_lw("lw 0x064 now hits", 0x064, HIT, 0xCAFEF00D);
    // set 0 holds 0x000 and 0x100 right now; a store miss to 0x184 shouldn't touch either
    sw(0x184, 0x11111111);
    check_lw("0x000 still hits after store miss", 0x000, HIT, 0xA0007700);
    check_lw("0x100 still hits after store miss", 0x10C, HIT, 0xD000BEEF);
    check_lw("0x184 still misses", 0x184, MISS, 0x11111111);

    printf("-- reset clears valid bits --\n");
    top->rst = 1; tick(); top->rst = 0; top->eval();
    check_lw("lw 0x008 misses after reset", 0x008, MISS, 0x12345678);

    tfp->close();
    printf("\n%d failed\n", fails);
    delete top;
    return fails != 0;
}
