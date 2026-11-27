#include "Vamo_fsm.h"
#include "verilated.h"
#include "verilated_vcd_c.h"
#include <cstdio>
#include <cstdint>

Vamo_fsm *top;
VerilatedVcdC *tfp;
int t = 0;
int fails = 0;

// one full clock cycle
void tick()
{
    top->clk = 0; top->eval(); tfp->dump(t++);
    top->clk = 1; top->eval(); tfp->dump(t++);
}

// check outputs before the clock edge
void check(const char *name, int exp_stall, int exp_we)
{
    top->eval();
    bool ok = (top->stall == exp_stall) && (top->amo_we == exp_we);
    printf("%-26s stall=%d we=%d exp=%d,%d %s\n",
           name, top->stall, top->amo_we, exp_stall, exp_we, ok ? "PASS" : "FAIL");
    if (!ok) fails++;
}

int main(int argc, char **argv, char **env)
{
    Verilated::commandArgs(argc, argv);
    Verilated::traceEverOn(true);
    top = new Vamo_fsm;
    tfp = new VerilatedVcdC;
    top->trace(tfp, 99);
    tfp->open("amo_fsm.vcd");

    // reset
    top->amo = 0; 
    top->rd_data = 0; 
    top->cache_stall = 0; 
    top->rst = 1;
    tick(); tick();
    top->rst = 0;

    // no amo: stays idle
    check("idle, no amo", 0, 0);
    tick();

    // amo arrives
    top->amo = 1;
    check("idle, amo arrives", 1, 0);
    tick();

    // READ: memory gives the old value
    top->rd_data = 0x12345678;
    check("read", 1, 0);
    tick();

    // WRITE: old value saved, write for one cycle
    check("write", 0, 1);
    bool ok = (top->old_val == 0x12345678);
    printf("%-26s old_val=%08X exp=12345678 %s\n",
           "old value saved", top->old_val, ok ? "PASS" : "FAIL");
    if (!ok) fails++;
    tick();

    // pipeline moved on, back to idle
    top->amo = 0;
    check("back to idle", 0, 0);
    tick();

        // a second amo works too
    top->amo = 1;
    check("second amo arrives", 1, 0);
    tick();
    check("second read", 1, 0);
    tick();
    check("second write", 0, 1);
    tick();

    // cache miss during READ: fsm should wait
    top->amo = 1;
    check("third amo arrives", 1, 0);
    tick();
    top->cache_stall = 1;
    check("read, cache busy", 1, 0);
    tick();
    check("still read", 1, 0);      // didn't move on
    top->cache_stall = 0;
    top->rd_data = 0xCAFEF00D;
    tick();
    check("write after miss", 0, 1);
    ok = (top->old_val == 0xCAFEF00D);
    printf("%-26s old_val=%08X exp=CAFEF00D %s\n",
           "old value after miss", top->old_val, ok ? "PASS" : "FAIL");
    if (!ok) fails++;
    tick();
    top->amo = 0;

    printf("\n%s: %d failed\n", fails ? "FAILED" : "ALL PASSED", fails);
    tfp->close();
    delete top;
    return fails ? 1 : 0;
}
