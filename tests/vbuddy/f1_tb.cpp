// Vbuddy testbench for the F1 starting lights program (tests/asm/f1.s) running on top.
//   LED bar  = a0[7:0], i.e. the 8 F1 lights
//   7-seg    = your reaction time in ms, after the lights go out
//   TFT      = header and cycle count
//
// When all the lights go out, press the Vbuddy rotary encoder button as fast as
// you can. Your reaction time is shown on the 7-segment display, like Lab 3.
// Press 'q' in the terminal to quit.
//
// usage: ./Vtop [max cycles]      (default: run until 'q')
// run from the repo root: vbuddy.cfg must be there, and instr_mem loads
// tests/test_instr_bytes.mem relative to it.
// No waveform is recorded, because the program runs for millions of cycles.

#include "Vtop.h"
#include "verilated.h"
#include "../vbuddy.cpp"
#include <cstdio>
#include <cstdlib>

#define POLL_EVERY 20000    // cycles between Vbuddy button/keyboard checks (each is a serial round trip)

static void showDecimal(int value) {        // 4 decimal digits on 7-seg digits 4..1
    for (int d = 1; d <= 4; d++) {
        vbdHex(d, value % 10);
        value /= 10;
    }
}

int main(int argc, char** argv, char** env) {
    Verilated::commandArgs(argc, argv);
    long max_cycles = argc > 1 ? atol(argv[1]) : -1;   // -1 = no limit

    Vtop* top = new Vtop;

    if (vbdOpen() != 1) return -1;
    vbdHeader("F1 on RISC-V");
    vbdSetMode(1);                  // one-shot: each button press gives one flag pulse
    vbdBar(0);
    showDecimal(0);

    // reset for 2 clock cycles
    top->clk = 0;
    top->rst = 1;
    top->trigger = 0;               // not used yet: the program starts automatically
    for (int i = 0; i < 2; i++) {
        top->clk = 1; top->eval();
        top->clk = 0; top->eval();
    }
    top->rst = 0;

    uint32_t prev = top->a0 & 0xFF;
    bool waiting = false;           // lights are out, timing the reaction

    for (long cycle = 0; max_cycles < 0 || cycle < max_cycles; cycle++) {
        top->clk = 1; top->eval();
        top->clk = 0; top->eval();

        uint32_t lights = top->a0 & 0xFF;
        if (lights != prev) {
            vbdBar(lights);
            if (prev == 0xFF && lights == 0) {      // lights out: start the stopwatch
                vbdInitWatch();
                vbdFlag();                          // clear any early press
                waiting = true;
            }
            prev = lights;
        }

        if (cycle % POLL_EVERY == 0) {
            if (waiting && vbdFlag()) {
                int ms = vbdElapsed();
                showDecimal(ms);
                printf("reaction time: %d ms\n", ms);
                waiting = false;
            }
            if (cycle % (POLL_EVERY * 50) == 0) vbdCycle(cycle);
            if (Verilated::gotFinish() || vbdGetkey() == 'q') break;
        }
    }

    vbdClose();
    top->final();
    delete top;
    return 0;
}
