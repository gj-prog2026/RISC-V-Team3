#include "Vamo_alu.h"
#include "verilated.h"
#include "verilated_vcd_c.h"
#include <cstdio>
#include <cstdint>

// funct5 codes
#define AMOADD  0x00
#define AMOSWAP 0x01
#define AMOXOR  0x04
#define AMOOR   0x08
#define AMOAND  0x0C
#define AMOMIN  0x10
#define AMOMAX  0x14
#define AMOMINU 0x18
#define AMOMAXU 0x1C

int main(int argc, char **argv, char **env)
{
    int t = 0;      // trace time step
    int fails = 0;  // number of failed checks

    // init top verilog instance
    Verilated::commandArgs(argc, argv);
    // enable tracing globally
    Verilated::traceEverOn(true);
    Vamo_alu *top = new Vamo_alu;
    // create the trace writer and attach it to the DUT
    VerilatedVcdC *tfp = new VerilatedVcdC;
    top->trace(tfp, 99);
    tfp->open("amo_alu.vcd");

    // one test case: set inputs, evaluate, dump, compare
    auto check = [&](const char *name, uint8_t f5, uint32_t old_v, uint32_t rs2, uint32_t exp) {
        top->funct5  = f5;
        top->old_val = old_v;
        top->rs2     = rs2;
        top->eval();              // combinational, so no clock needed
        tfp->dump(t++);
        bool ok = (top->new_val == exp);
        printf("%-22s old=%08X rs2=%08X new=%08X exp=%08X %s\n",
               name, old_v, rs2, top->new_val, exp, ok ? "PASS" : "FAIL");
        if (!ok) fails++;
    };

    // one check per op
    check("add",              AMOADD,  5,          3,          8);
    check("swap",             AMOSWAP, 0x12345678, 0xCAFEBABE, 0xCAFEBABE);
    check("xor",              AMOXOR,  0xF0F0F0F0, 0xFF00FF00, 0x0FF00FF0);
    check("or",               AMOOR,   0xF0F0F0F0, 0x0F0F0F0F, 0xFFFFFFFF);
    check("and",              AMOAND,  0xF0F0F0F0, 0xFF00FF00, 0xF000F000);

    // edge cases where signed and unsigned disagree
    check("add wraps",        AMOADD,  0xFFFFFFFF, 1,          0);
    check("min signed",       AMOMIN,  0x80000000, 0x7FFFFFFF, 0x80000000);
    check("minu same inputs", AMOMINU, 0x80000000, 0x7FFFFFFF, 0x7FFFFFFF);
    check("max signed -1 v 1",AMOMAX,  0xFFFFFFFF, 1,          1);
    check("maxu -1 v 1",      AMOMAXU, 0xFFFFFFFF, 1,          0xFFFFFFFF);
    check("min equal",        AMOMIN,  5,          5,          5);
    check("max equal",        AMOMAX,  5,          5,          5);

    printf("\n%s: %d failure(s)\n", fails ? "FAILED" : "ALL PASSED", fails);

    tfp->close();
    delete top;
    return fails ? 1 : 0;
}