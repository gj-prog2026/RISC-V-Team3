// Testbench for fpga/linux/run_sim.sh: reset, then run the CPU for N cycles with no
// waveform. The UART prints each character it sends (added to the copy of uart_reg.sv).
#include "Vtop.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>

int main(int argc, char** argv) {
    VerilatedContext* ctx = new VerilatedContext;
    ctx->commandArgs(argc, argv);
    Vtop* top = new Vtop{ctx};
    long long n = argc > 1 ? atoll(argv[1]) : 60000000;

    top->trigger = 0;
    top->uart0_rx = 1;                   // receive line idle
    top->uart1_rx = 1; 
    top->rst = 1;
    for (int i = 0; i < 4; i++) { top->clk = 0; top->eval(); top->clk = 1; top->eval(); }
    top->rst = 0;

    long long c;
    for (c = 0; c < n && !ctx->gotFinish(); c++) {
        top->clk = 0; top->eval();
        top->clk = 1; top->eval();
        if (c % 10000000 == 0) fprintf(stderr, "[%lld M cycles]\n", c / 1000000);
    }
    fprintf(stderr, "\n[simulation stopped after %lld cycles]\n", c);
    top->final();
    return 0;
}
