// i-cache testbench: icache.sv on its own, with a simple memory model on the arbiter's I port.
// The model takes a request, waits LAT cycles, then pulses MemReady for one cycle
// (like the sdram controller behind the arbiter, it finishes a request once it has started).
#include "Vicache.h"
#include "verilated.h"
#include <cstdio>
#include <cstdint>

Vicache *top;
int fails = 0, checks = 0;
int reqs = 0;                 // number of memory requests served

const int LAT = 4;            // memory latency in cycles
bool mem_busy = false;
int mem_count = 0;
uint32_t mem_addr = 0;

uint32_t mem_word(uint32_t a) { return (a & ~3u) ^ 0x13579BDFu; }   // fake instruction at each address

void check(const char *name, uint32_t got, uint32_t exp) {
    checks++;
    if (got == exp) printf("%-30s PASS\n", name);
    else { printf("%-30s FAIL: got 0x%08x expected 0x%08x\n", name, got, exp); fails++; }
}

// one clock: the memory model samples MemReq/MemAddr at the rising edge, like the arbiter
void tick() {
    top->clk = 0; top->eval();
    bool req = top->MemReq, ready_now = top->MemReady;
    uint32_t addr = top->MemAddr;
    top->clk = 1; top->eval();
    top->MemReady = 0;
    if (ready_now) mem_busy = false;
    else if (!mem_busy && req) { mem_busy = true; mem_count = 0; mem_addr = addr; }
    if (mem_busy && ++mem_count == LAT) {
        top->MemReady = 1;
        top->MemRData = mem_word(mem_addr);
        reqs++;
    }
    top->eval();
}

void reset() {
    top->rst = 1; top->Flush = 0; top->MemReady = 0; top->PC = 0x80000000;
    mem_busy = false;
    tick(); tick();
    top->rst = 0; top->eval();
}

// fetch at pc: wait until Miss drops, return the cycles it took (0 = hit)
int fetch(uint32_t pc) {
    top->PC = pc; top->eval();
    int cycles = 0;
    while (top->Miss && cycles < 100) { tick(); cycles++; }
    return cycles;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    top = new Vicache;
    reset();

    // miss then hit
    int c = fetch(0x80000000);
    check("cold miss stalls", c > 0, 1);
    check("miss returns the word", top->Instr, mem_word(0x80000000));
    tick();
    check("second fetch hits", fetch(0x80000000), 0);
    check("no request on a hit", top->MemReq, 0);

    // fill all 64 lines
    reset(); reqs = 0;
    for (uint32_t i = 0; i < 64; i++) { fetch(0x80001000 + 4 * i); tick(); }
    check("64 misses, 64 requests", reqs, 64);
    int bad = 0;
    for (uint32_t i = 0; i < 64; i++) {
        uint32_t pc = 0x80001000 + 4 * i;
        if (fetch(pc) != 0 || top->Instr != mem_word(pc)) bad++;
        tick();
    }
    check("all 64 lines hit", bad, 0);

    // conflict: same line, new tag
    check("new tag misses", fetch(0x80001100) > 0, 1);
    check("returns the new word", top->Instr, mem_word(0x80001100));
    tick();
    check("old tag evicted", fetch(0x80001000) > 0, 1);
    tick();

    // boot rom is not cached
    top->PC = 0xBFC00000; top->eval();
    check("boot rom: no miss", top->Miss, 0);
    check("boot rom: no request", top->MemReq, 0);
    tick();

    // PC moves during a fill
    reset();
    top->PC = 0x80002000; top->eval();
    tick(); tick();                         // request accepted for 0x80002000
    top->PC = 0x80003004; top->eval();      // e.g. a taken branch
    check("Miss held during old fill", top->Miss, 1);
    check("memory keeps old address", top->MemAddr, 0x80002000);
    fetch(0x80003004);
    check("new PC fills after", top->Instr, mem_word(0x80003004));
    tick();
    check("old fill was written", fetch(0x80002000), 0);
    tick();

    // fence.i flush
    top->Flush = 1; top->eval();
    check("FlushDone low first cycle", top->FlushDone, 0);
    tick();
    check("FlushDone high next cycle", top->FlushDone, 1);
    top->Flush = 0; tick();
    check("line invalid after flush", fetch(0x80002000) > 0, 1);
    tick();

    // flush during a fill waits for it
    top->PC = 0x80004000; top->eval();
    tick(); tick();                         // fill starts
    top->Flush = 1; top->eval();
    int waited = 0;
    while (!top->FlushDone && waited < 100) { tick(); waited++; }
    check("flush waits for the fill", waited >= LAT - 1 && !mem_busy, 1);
    top->Flush = 0; tick();

    printf("\n%d checks\n", checks);
    if (fails == 0) printf("ICACHE TB: ALL PASSED\n");
    else            printf("ICACHE TB: %d FAILED\n", fails);
    delete top;
    return fails ? 1 : 0;
}
