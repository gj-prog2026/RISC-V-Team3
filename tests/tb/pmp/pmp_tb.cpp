#include "Vpmp.h"
#include "verilated.h"
#include <cstdio>
#include <cstdint>

Vpmp *top;
int fails = 0;
int checks = 0;

enum { R = 1, W = 2, X = 4, TOR = 8, NA4 = 16, NAPOT = 24, L = 0x80 };

void tick() {
    top->clk = 0; top->eval();
    top->clk = 1; top->eval();
}

void reset() {
    top->rst = 1; tick(); top->rst = 0; top->csr_write = 0; tick();
}

void csr_write(int a, uint32_t v) {
    top->csr_write = 1; top->csr_addr = a; top->csr_wdata = v;
    tick();
    top->csr_write = 0; top->eval();
}

uint32_t csr_read(int a) {
    top->csr_addr = a; top->eval();
    return top->csr_rdata;
}

// set cfg byte i and pmpaddr i, keeping the other 3 bytes of that pmpcfg
void set_entry(int i, uint8_t c, uint32_t a) {
    csr_write(0x3b0 + i, a);
    uint32_t v = csr_read(0x3a0 + i/4);
    v = (v & ~(0xffu << 8*(i%4))) | (uint32_t)c << 8*(i%4);
    csr_write(0x3a0 + i/4, v);
}

void check(const char *name, int got, int exp) {
    checks++;
    if (got == exp) printf("%-18s PASS\n", name);
    else { printf("%-18s FAIL: got %d expected %d\n", name, got, exp); fails++; }
}

// drive one access, return the fault from that checker
int data(int priv, uint32_t a, int size, bool rd, bool wr, int mprv = 0, int mpp = 0) {
    top->priv = priv; top->mprv = mprv; top->mpp = mpp;
    top->d_addr = a; top->d_size = size; top->d_read = rd; top->d_write = wr;
    top->eval();
    return top->d_fault;
}
int load(int priv, uint32_t a)  { return data(priv, a, 2, 1, 0); }
int store(int priv, uint32_t a) { return data(priv, a, 2, 0, 1); }
int fetch(int priv, uint32_t a) {
    top->priv = priv; top->i_addr = a; top->eval();
    return top->i_fault;
}
int walk(uint64_t pa) {
    top->p_addr = pa; top->eval();
    return top->p_fault;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    top = new Vpmp;

    //after reset: no entries, m-mode can do anything, s/u nothing
    reset();
    check("reset m load", load(3, 0x1000), 0);
    check("reset u store", store(0, 0x1000), 1);

    //TOR [0x1000, 0x2000) with R X
    set_entry(0, 0, 0x1000 >> 2);
    set_entry(1, TOR | R | X, 0x2000 >> 2);
    check("tor first word", load(0, 0x1000), 0);
    check("tor just after", load(0, 0x2000), 1);
    check("tor no W", store(0, 0x1000), 1);

    //NA4 at 0x3000, NAPOT 4 KB at 0x4000 with R only
    reset();
    set_entry(0, NA4 | R | W, 0x3000 >> 2);
    set_entry(1, NAPOT | R, (0x4000 >> 2) | 0x1ff);
    check("na4 hit", store(1, 0x3000), 0);
    check("na4 next word", store(1, 0x3004), 1);
    check("napot last word", load(1, 0x4ffc), 0);
    check("napot just after", load(1, 0x5000), 1);
    check("napot no X", fetch(1, 0x4800), 1);

    //priority: entry 0 (32 B, no perms) wins over entry 1 (8 KB, rwx)
    reset();
    set_entry(0, NAPOT, (0x8000 >> 2) | 0x3);
    set_entry(1, NAPOT | R | W | X, (0x8000 >> 2) | 0x3ff);
    check("prio entry 0", load(1, 0x8010), 1);
    check("prio entry 1", load(1, 0x8020), 0);

    //partial match: a word hanging off a region fails, even in m-mode
    reset();
    set_entry(0, NAPOT | R | W | L, (0x9000 >> 2) | 0x1);  // 16 B at 0x9000, locked
    set_entry(1, NAPOT | R | W | X, 0xffffffff);           // everything else
    check("partial s", load(1, 0x900e), 1);
    check("partial m", load(3, 0x900e), 1);

    //lock: m-mode obeys a locked entry, writes to it are ignored
    reset();
    set_entry(0, 0, 0xa000 >> 2);
    set_entry(1, TOR | R | X | L, 0xb000 >> 2);
    check("lock m store", store(3, 0xa100), 1);
    check("lock m outside", store(3, 0xc000), 0);
    csr_write(0x3a0, 0x00001f00);                          // try to unlock entry 1
    check("lock cfg kept", (csr_read(0x3a0) >> 8 & 0xff) == (TOR | R | X | L), 1);

    //WARL: R=0 W=1 is stored as W=0
    reset();
    csr_write(0x3a1, 0x00000012);                          // NA4, W, no R
    check("warl W dropped", csr_read(0x3a1) & W, 0);

    //mprv: m-mode store checked as u-mode when MPRV = 1, MPP = U
    reset();
    set_entry(0, NAPOT | R | X, (0xd000 >> 2) | 0x1ff);
    check("mprv u store", data(3, 0xd000, 2, 0, 1, 1, 0), 1);

    //walker pa is 34 bits: bit 32 set must not wrap onto 0x1000
    reset();
    set_entry(0, NAPOT | R, (0x1000 >> 2) | 0x1ff);
    check("walker wrap", walk(0x100001000ull), 1);

    printf("%d checks\n", checks);
    if (fails) printf("PMP TB: %d FAILED\n", fails); else printf("PMP TB: ALL PASSED\n");
    delete top;
    return fails ? 1 : 0;
}
