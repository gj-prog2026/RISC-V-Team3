// Unit testbench for fence.i: control_unit decode, hazard_unit stalls/flushes and
// the icache_stub flush handshake (stub takes 2 cycles), all wrapped in fencei_tb_top.sv.
//
// usage: ./obj_dir/fencei_tb/Vfencei_tb_top
//   runs 6 tests, prints PASS/FAIL for each, returns 0 if every test passes
//   waveforms go to tests/waves/fencei.vcd
// run from the repo root, or just use tests/tb/fencei/run_fencei_tb.sh

#include "Vfencei_tb_top.h"
#include "verilated.h"
#include "verilated_vcd_c.h"
#include <cstdio>
#include <cstdint>

static Vfencei_tb_top* top;
static VerilatedVcdC*  tfp;
static uint64_t ticks  = 0;
static int      errors = 0;     // wrong signals in the current test

// one clock cycle: rising edge, then falling edge
static void tick() {
    top->clk = 1; top->eval(); tfp->dump(ticks++);
    top->clk = 0; top->eval(); tfp->dump(ticks++);
}

// reset for 2 clock cycles, nop in decode, no fence.i in execute, no d-cache stall
static void reset() {
    top->rst      = 1;
    top->Instr_D  = 0x00000013;
    top->FenceI_E = 0;
    top->CacheStall = 0;
    tick(); tick();
    top->rst = 0; top->eval();
}

// put an instruction in decode (combinational, no clock needed)
static void decode(uint32_t instr) { top->Instr_D = instr; top->eval(); }

// compare one output with what we expect, print it if it is wrong
static void check(const char* name, int got, int expected) {
    if (got != expected) {
        printf("    %s = %d (expected %d)\n", name, got, expected);
        errors++;
    }
}
#define CHECK(sig, exp) check(#sig, top->sig, exp)

// fence.i waiting: F/D/E held, nothing flushed, M/W keep going
static void expectWaiting() {
    CHECK(ICacheFlush, 1);
    CHECK(ICacheFlushDone, 0);
    CHECK(Stall_F, 1);
    CHECK(Stall_D, 1);
    CHECK(Stall_E, 1);
    CHECK(Stall_M, 0);
    CHECK(Stall_W, 0);
    CHECK(Flush_D, 0);
    CHECK(Flush_E, 0);
}

// fence.i leaving: redirect to PC+4, D and E flushed
static void expectLeaving() {
    CHECK(ICacheFlushDone, 1);
    CHECK(PcSrc_E, 1);
    CHECK(Stall_F, 0);
    CHECK(Stall_E, 0);
    CHECK(Flush_D, 1);
    CHECK(Flush_E, 1);
}

// ---------------- tests ----------------

static void decodeFenceI() {
    decode(0x0000100F);                 // fence.i
    CHECK(FenceI_D, 1);
}

static void decodeOthersNotFenceI() {
    decode(0x0FF0000F);                 // fence (funct3 000)
    CHECK(FenceI_D, 0);
    decode(0x00001013);                 // slli x0, x0, 0 (funct3 001, other opcode)
    CHECK(FenceI_D, 0);
    decode(0x00000013);                 // nop
    CHECK(FenceI_D, 0);
}

static void noFenceNoStall() {
    for (int i = 0; i < 5; i++) {
        CHECK(ICacheFlush, 0);
        CHECK(Stall_F, 0);
        CHECK(Flush_D, 0);
        tick();
    }
}

static void waitsForICacheThenRedirects() {
    top->FenceI_E = 1; top->eval();
    expectWaiting();                    // cycle 0
    tick(); expectWaiting();            // cycle 1
    tick(); expectLeaving();            // cycle 2, stub done
}

static void waitsForOlderStoreToo() {
    // i-cache done but a store ahead is still stalling the d-cache
    top->FenceI_E = 1; top->CacheStall = 1; top->eval();
    tick(); tick();
    CHECK(ICacheFlushDone, 1);
    CHECK(Stall_F, 1);
    CHECK(Stall_M, 1);
    CHECK(Flush_D, 0);
    CHECK(Flush_E, 0);
    tick();                             // done stays high while held
    CHECK(ICacheFlushDone, 1);
    top->CacheStall = 0; top->eval();   // store done, now it leaves
    expectLeaving();
}

static void backToBackFenceIWaitsAgain() {
    top->FenceI_E = 1; top->eval();
    tick(); tick(); expectLeaving();
    top->FenceI_E = 0; top->eval(); tick();          // bubble after the flush
    CHECK(ICacheFlushDone, 0);
    top->FenceI_E = 1; top->eval();     // next fence.i
    expectWaiting();
    tick(); expectWaiting();
    tick(); expectLeaving();
}

// ---------------- runner ----------------

static int passed = 0, failed = 0;

static void run(const char* name, void (*test)()) {
    printf("%s\n", name);
    reset();
    errors = 0;
    test();
    if (errors == 0) { printf("  -> PASS\n"); passed++; }
    else             { printf("  -> FAIL\n"); failed++; }
}

int main(int argc, char** argv, char** env) {
    Verilated::commandArgs(argc, argv);
    Verilated::traceEverOn(true);
    top = new Vfencei_tb_top;
    tfp = new VerilatedVcdC;
    top->trace(tfp, 99);
    tfp->open("tests/waves/fencei.vcd");
    top->clk = 0;

    run("decode fence.i",                 decodeFenceI);
    run("decode others are not fence.i",  decodeOthersNotFenceI);
    run("no fence.i, no stall",           noFenceNoStall);
    run("waits for i-cache, redirects",   waitsForICacheThenRedirects);
    run("waits for older store too",      waitsForOlderStoreToo);
    run("back to back fence.i",           backToBackFenceIWaitsAgain);

    printf("\n%d passed, %d failed -> %s\n", passed, failed, failed == 0 ? "PASS" : "FAIL");

    tfp->close();
    top->final();
    delete tfp;
    delete top;
    return failed == 0 ? 0 : 1;
}