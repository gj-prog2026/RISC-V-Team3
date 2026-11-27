// Vbuddy testbench for top: runs tests/test_instr_bytes.mem and shows a0 on Vbuddy.
//   7-seg digits 5..1 = a0[19:0] in hex, LED bar = a0[7:0], cycle count on the TFT.
//
// usage: ./obj_dir/Vtop <expected a0 in hex> [max cycles] [run|step|plot]
//   run  (default) full speed, stops when a0 == expected (same check as before)
//   step one clock cycle per press of the Vbuddy switch (one-shot flag mode)
//   plot plots a0[7:0] on the TFT and keeps running until max cycles or 'q';
//        it plots every N cycles, where N = the rotary encoder value at start (min 1)
// press 'q' in the terminal to quit at any time.
// run from the repo root: vbuddy.cfg must be in the folder you run from, and
// instr_mem loads tests/test_instr_bytes.mem relative to it.

#include "Vtop.h"
#include "verilated.h"
#include "verilated_vcd_c.h"
#include "../vbuddy.cpp"   // path from this file to vbuddy.cpp: change it if yours is elsewhere
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <unistd.h>

#define CYCLE_UPDATE 64    // in run/plot mode, refresh the cycle count every N cycles (each Vbuddy call is a serial round trip)

static void showA0(uint32_t a0) {
    for (int d = 1; d <= 5; d++)
        vbdHex(d, (a0 >> (4 * (d - 1))) & 0xF);
    vbdBar(a0 & 0xFF);
}

int main(int argc, char** argv, char** env) {
    Verilated::commandArgs(argc, argv);
    if (argc < 2) {
        printf("usage: %s <expected a0 (hex)> [max cycles] [run|step|plot]\n", argv[0]);
        return 2;
    }
    uint32_t expected = strtoul(argv[1], nullptr, 16);
    int max_cycles    = argc > 2 ? atoi(argv[2]) : 100000;
    const char* mode  = argc > 3 ? argv[3] : "run";
    bool step = strcmp(mode, "step") == 0;
    bool plot = strcmp(mode, "plot") == 0;

    Verilated::traceEverOn(true);
    Vtop* top = new Vtop;
    VerilatedVcdC* tfp = new VerilatedVcdC;
    top->trace(tfp, 99);
    tfp->open("top.vcd");
    uint64_t ticks = 0;

    if (vbdOpen() != 1) return -1;
    vbdHeader("RISC-V top");
    if (step) vbdSetMode(1);   // one-shot: each press gives one flag pulse

    int plot_every = 1;
    if (plot) {
        plot_every = vbdValue();
        if (plot_every < 1) plot_every = 1;
        printf("plotting a0[7:0] every %d cycles\n", plot_every);
    }

    // reset for 2 clock cycles
    top->clk = 0;
    top->rst = 1;
    for (int i = 0; i < 2; i++) {
        top->clk = 1; top->eval(); tfp->dump(ticks++);
        top->clk = 0; top->eval(); tfp->dump(ticks++);
    }
    top->rst = 0;

    uint32_t prev_a0 = top->a0;
    showA0(prev_a0);

    int cycle;
    int first_match = -1;
    bool quit = false;
    for (cycle = 0; cycle < max_cycles; cycle++) {
        if (step) {                       // wait for a switch press
            while (!vbdFlag()) {
                if (vbdGetkey() == 'q') { quit = true; break; }
            }
            if (quit) break;
        }

        // one clock cycle: rising edge, then falling edge (regfile writes on the falling edge)
        top->clk = 1; top->eval(); tfp->dump(ticks++);
        top->clk = 0; top->eval(); tfp->dump(ticks++);

        uint32_t a0 = top->a0;
        if (a0 != prev_a0) {
            showA0(a0);
            prev_a0 = a0;
        }
        if (step) printf("cycle %d: a0 = 0x%08X\n", cycle, a0);
        if (plot && cycle % plot_every == 0) vbdPlot(a0 & 0xFF, 0, 255);
        if (step || cycle % CYCLE_UPDATE == 0) vbdCycle(cycle);

        if (a0 == expected && first_match < 0) {
            first_match = cycle;
            if (!plot) break;             // same stop rule as the old testbench
        }
        if (Verilated::gotFinish() || vbdGetkey() == 'q') { quit = true; break; }
    }

    vbdCycle(cycle);
    bool pass = first_match >= 0;
    if (pass) printf("  a0 reached 0x%08X at cycle %d -> PASS\n", expected, first_match);
    else      printf("  a0 = 0x%08X (expected 0x%08X) after %d cycles -> FAIL\n", top->a0, expected, cycle);
    vbdHeader(pass ? "PASS" : "FAIL");

    // keep the Vbuddy display up until 'q'
    if (!quit) {
        printf("press q to quit\n");
        while (vbdGetkey() != 'q') usleep(10000);
    }

    vbdClose();
    tfp->close();
    top->final();
    delete tfp;
    delete top;
    return pass ? 0 : 1;
}