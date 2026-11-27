#include "Vlrsc.h"
#include "verilated.h"
#include "verilated_vcd_c.h"
#include <cstdio>
#include <cstdint>

Vlrsc *top;
VerilatedVcdC *tfp;
int t = 0;
int fails = 0;

// one full clock cycle
void tick()
{
    top->clk = 0; top->eval(); tfp->dump(t++);
    top->clk = 1; top->eval(); tfp->dump(t++);
}

// clear all control inputs
void idle()
{
    top->lr = 0; top->sc = 0; top->we = 0; top->stall = 0;
}

void do_lr(uint32_t a)    { idle(); top->lr = 1; top->addr = a; tick(); }
void do_store(uint32_t a) { idle(); top->we = 1; top->addr = a; tick(); }

// SC: check sc_pass before the edge, then clock it
void do_sc(const char *name, uint32_t a, int exp)
{
    idle(); top->sc = 1; top->addr = a;
    top->eval();
    bool ok = (top->sc_pass == exp);
    printf("%-30s addr=%08X sc_pass=%d exp=%d %s\n",
           name, a, top->sc_pass, exp, ok ? "PASS" : "FAIL");
    if (!ok) fails++;
    tick();
}

int main(int argc, char **argv, char **env)
{
    Verilated::commandArgs(argc, argv);
    Verilated::traceEverOn(true);
    top = new Vlrsc;
    tfp = new VerilatedVcdC;
    top->trace(tfp, 99);
    tfp->open("lrsc.vcd");

    // reset
    idle(); top->addr = 0; top->rst = 1;
    tick(); tick();
    top->rst = 0;

    do_sc("sc with no lr", 0x100, 0);

    do_lr(0x100);
    do_sc("lr then sc same addr", 0x100, 1);

    do_sc("second sc (already cleared)", 0x100, 0);

    do_lr(0x100);
    do_sc("lr then sc diff word", 0x200, 0);

    do_lr(0x100);
    do_sc("same word, diff byte", 0x103, 1);

    do_lr(0x100);
    do_store(0x102);
    do_sc("store same word breaks lock", 0x100, 0);

    do_lr(0x100);
    do_store(0x200);
    do_sc("store other word keeps lock", 0x100, 1);

    // lr while stalled should not lock
    idle(); top->lr = 1; top->stall = 1; top->addr = 0x100; tick();
    do_sc("lr during stall ignored", 0x100, 0);

    printf("\n%s: %d failure(s)\n", fails ? "FAILED" : "ALL PASSED", fails);
    tfp->close();
    delete top;
    return fails ? 1 : 0;
}