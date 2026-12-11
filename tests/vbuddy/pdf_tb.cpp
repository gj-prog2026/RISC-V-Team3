// Vbuddy testbench for the reference program tests/reference/pdf.s (Project_Brief repo, unchanged).
// Based on the Lab 2 task 1 testbench (sinegen_tb.cpp in Lab_2.md, appendix 1).
// As Reference_Prog.md says, a0 is only plotted once the pdf has been built, not every cycle:
// a point is plotted each time the CPU writes a0, which only happens in display (one write per bin),
// so each sweep of the pdf fills the 240-point screen from x = 0 (bins 240..254 are not plotted).
// usage: ./Vtop <header>     (data.hex holds the signal, see tests/run_pdf_vbuddy.sh)

#include "verilated.h"
#include "Vtop.h"
#include "Vtop___024root.h"   // to see the write port (Rd_W, RegWrite_W), built with --public-flat-rw

#include "../vbuddy.cpp"      // include vbuddy code
#define MAX_SIM_CYC 100000000
#define PDF_BINS 255          // display sends bins 0..254 to a0
#define PLOT_SZ 240           // vbdPlot clears the screen after 240 points

int main(int argc, char **argv, char **env) {
  int simcyc;     // simulation clock count
  int tick;       // each clk cycle has two ticks for two edges
  int nwrite = 0; // number of a0 writes so far, one per bin
  bool a0write;   // a0 is written in this cycle

  Verilated::commandArgs(argc, argv);   // +flash=<file> loads the samples at 0x10000
  // init top verilog instance
  Vtop* top = new Vtop;
  // no trace dump: building the pdf takes hundreds of thousands of cycles

  // init Vbuddy
  if (vbdOpen()!=1) return(-1);
  vbdHeader(argc > 1 ? argv[1] : "pdf");

  // initialize simulation inputs
  top->clk = 1;
  top->rst = 1;

  // run simulation for MAX_SIM_CYC clock cycles
  for (simcyc=0; simcyc<MAX_SIM_CYC; simcyc++) {
    // the instruction in Writeback writes a0 on this cycle's falling edge
    a0write = top->rootp->top__DOT__RegWrite_W && (top->rootp->top__DOT__Rd_W == 10);
    // toggle clock
    for (tick=0; tick<2; tick++) {
      top->clk = !top->clk;
      top->eval ();
    }
    top->rst = (simcyc < 2);    // reset for the first 2 cycles

    // plot a0 once per bin
    if (a0write) {
      if (nwrite % PDF_BINS < PLOT_SZ)
        vbdPlot(int (top->a0) & 0xFF, 0, 255);
      nwrite++;
    }
    if (simcyc % 20000 == 0)    // cycle count, not every cycle (each Vbuddy call is a serial round trip)
      vbdCycle(simcyc);

    // either simulation finished, or 'q' is pressed (only checked when Vbuddy is used anyway)
    if ((Verilated::gotFinish()) || ((a0write || simcyc % 20000 == 0) && vbdGetkey()=='q'))
      exit(0);                // ... exit if finish OR 'q' pressed
  }

  vbdClose();     // ++++
  exit(0);
}
