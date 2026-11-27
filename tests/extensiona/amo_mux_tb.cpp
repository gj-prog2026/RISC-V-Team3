#include "Vamo_mux.h"
#include "verilated.h"
#include "verilated_vcd_c.h"
#include <cstdio>
#include <cstdint>

Vamo_mux *top;
VerilatedVcdC *tfp;
int t = 0;
int fails = 0;

// clear all inputs
void clear()
{
    top->mem_write = 0; top->mem_read = 0;
    top->amo = 0; top->sc = 0; top->sc_pass = 0; top->amo_we = 0;
    top->rs2     = 0x11111111;
    top->new_val = 0x22222222;
    top->old_val = 0x33333333;
    top->rd_data = 0x44444444;
}

// evaluate and compare outputs
void check(const char *name, int exp_we, uint32_t exp_wdata, uint32_t exp_result)
{
    top->eval();
    tfp->dump(t++);
    bool ok = (top->wr_en == exp_we) &&
              (top->wr_data == exp_wdata) &&
              (top->result == exp_result);
    printf("%-14s we=%d wdata=%08X result=%08X %s\n",
           name, top->wr_en, top->wr_data, top->result, ok ? "PASS" : "FAIL");
    if (!ok) fails++;
}

int main(int argc, char **argv, char **env)
{
    Verilated::commandArgs(argc, argv);
    Verilated::traceEverOn(true);
    top = new Vamo_mux;
    tfp = new VerilatedVcdC;
    top->trace(tfp, 99);
    tfp->open("amo_mux.vcd");

    // normal load: no write, rd gets memory data
    clear(); top->mem_read = 1;
    check("load", 0, 0x11111111, 0x44444444);

    // normal store: write rs2
    clear(); top->mem_write = 1;
    check("store", 1, 0x11111111, 0x44444444);

    // amo READ: no write yet, rd gets old value
    clear(); top->amo = 1;
    check("amo read", 0, 0x11111111, 0x33333333);

    // amo WRITE: write amo_alu result, rd gets old value
    clear(); top->amo = 1; top->amo_we = 1;
    check("amo write", 1, 0x22222222, 0x33333333);

    // sc pass: write rs2, rd = 0
    clear(); top->sc = 1; top->sc_pass = 1;
    check("sc pass", 1, 0x11111111, 0x00000000);

    // sc fail: no write, rd = 1
    clear(); top->sc = 1; top->sc_pass = 0;
    check("sc fail", 0, 0x11111111, 0x00000001);

    printf("\n%s: %d failed\n", fails ? "FAILED" : "ALL PASSED", fails);
    tfp->close();
    delete top;
    return fails ? 1 : 0;
}