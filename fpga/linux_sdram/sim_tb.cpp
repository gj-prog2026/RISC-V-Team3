// testbench for fpga/linux_sdram/run_sim.sh (cpu + sdram_ctrl + sdram_model)
// reset, run N cycles, dump boot.vcd. The UART prints each character it sends (added to the copy of uart_reg.sv).
#include "Vtop.h"
#include "verilated.h"
#include "verilated_vcd_c.h"
#include <cstdio>
#include <cstdlib>

int main(int argc, char** argv) {
    VerilatedContext* ctx = new VerilatedContext;
    ctx->commandArgs(argc, argv);
    Vtop* top = new Vtop{ctx};
    ctx->traceEverOn(true);
    VerilatedVcdC* tfp = new VerilatedVcdC;
    top->trace(tfp, 99);
    tfp->open("boot.vcd");
    long long n = argc > 1 ? atoll(argv[1]) : 60000000;

    top->trigger = 0;
    top->rst = 1;
    // reset loop
    for (int i = 0; i < 4; i++){ 
        top->clk = 0; 
        top->eval(); 
        top->clk = 1; 
        top->eval(); 
    }
    top->rst = 0;

    long long c;
    for (c = 0; c < n && !ctx->gotFinish(); c++) {
        top->clk = 0; 
        top->eval();
        if (c >= 8500000000LL && c < 8500200000LL) tfp->dump((uint64_t)(2*(c - 8500000000LL)));
        top->clk = 1; 
        top->eval();
        if (c >= 8500000000LL && c < 8500200000LL) tfp->dump((uint64_t)(2*(c - 8500000000LL) + 1));
        if (c % 10000000 == 0) fprintf(stderr, "[%lld M cycles]\n", c / 1000000);
    }
    fprintf(stderr, "\n[simulation stopped after %lld cycles]\n", c);
    tfp->close();
    top->final();
    return 0;
}
