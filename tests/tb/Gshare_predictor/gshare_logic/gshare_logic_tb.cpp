#include "Vgshare_logic.h"
#include "verilated.h"
#include "verilated_vcd_c.h"
#include <iostream>
#include <cstdint>

int failures = 0;
int checks = 0;

void check(bool condition, int cycle, const char* signal) {
    checks++;
    if (!condition) {
        std::cerr << "FAIL: cycle " << cycle
                  << " - " << signal << std::endl;
        failures++;
    }
}

int main(int argc, char **argv) {
    int i;
    int clk;

    Verilated::commandArgs(argc, argv);
    Vgshare_logic* top = new Vgshare_logic;

    // Initialise trace dump
    Verilated::traceEverOn(true);
    VerilatedVcdC* tfp = new VerilatedVcdC;
    top->trace(tfp, 99);
    tfp->open("gshare_logic.vcd");

    unsigned int ghr = 0;
    unsigned int pht[32] = {};

    // Initialise simulation inputs
    top->clk = 0;
    top->rst = 1;
    top->Pc_F = 0;
    top->UpdateValid_E = 0;
    top->ActualTaken_E = 0;
    top->PHT_Index_E = 0;

    // Run simulation for 78 clock cycles
    for (i = 0; i < 78; i++) {
        top->rst = (i == 0 || i == 65 || i == 77);
        top->Pc_F = 0x114;
        top->UpdateValid_E = 0;
        top->ActualTaken_E = 0;
        top->PHT_Index_E = 0;

        if (i >= 1 && i <= 32) {
            // Train every PHT entry once from 01 to 10.
            // Compensate for GHR to select a specific Fetch index.
            unsigned int index = i - 1;
            top->Pc_F = 0x100 + ((index ^ ghr) << 2);
            top->PHT_Index_E = index;
            top->ActualTaken_E = 1;
            top->UpdateValid_E = 1;
        }
        else if (i >= 33 && i <= 64) {
            // Every entry must now predict Taken.
            unsigned int index = i - 33;
            top->Pc_F = 0x100 + ((index ^ ghr) << 2);
        }
        else if (i >= 66 && i <= 76) {
            // Train saved Execute index 7, independent of Fetch index.
            unsigned int index = (i == 66 || i == 69) ? 8 : 7;
            top->Pc_F = 0x100 + ((index ^ ghr) << 2);
            top->PHT_Index_E = 7;
            top->UpdateValid_E = (i != 69 && i != 76);
            // 01 -> 10 -> 11 -> 11, hold, then down to 00 and up to 10.
            top->ActualTaken_E = (i <= 69 || i >= 74);
        }
        else if (i == 77) {
            // Reset must override update.
            top->UpdateValid_E = 1;
            top->ActualTaken_E = 1;
            top->PHT_Index_E = 7;
        }

        for (clk = 0; clk < 2; clk++) {
            top->clk = clk;
            top->eval();
            tfp->dump(2*i + clk);

            if (clk == 1) {
                if (top->rst) {
                    ghr = 0;
                    for (int j = 0; j < 32; j++)
                        pht[j] = 1;
                }
                else if (top->UpdateValid_E) {
                    unsigned int index = top->PHT_Index_E;
                    if (top->ActualTaken_E) {
                        if (pht[index] < 3) pht[index]++;
                    }
                    else {
                        if (pht[index] > 0) pht[index]--;
                    }
                    ghr = ((ghr << 1) | top->ActualTaken_E) & 31;
                }
            }

            if (i == 0 && clk == 0) continue;

            unsigned int index = ((top->Pc_F >> 2) & 31) ^ ghr;
            check(top->PHT_Index_F == index, i, "PHT_Index_F");
            check(top->PredTaken_F == (pht[index] >= 2), i, "PredTaken_F");
        }

        if (Verilated::gotFinish() && i != 77) {
            check(false, i, "Unexpected finish");
            break;
        }
    }

    top->final();
    tfp->close();
    delete tfp;
    delete top;

    std::cout << "Checks: " << checks << std::endl;
    if (failures == 0)
        std::cout << "PASS: all gshare_logic tests passed." << std::endl;
    else
        std::cerr << "FAIL: " << failures << " checks failed." << std::endl;

    return (failures == 0) ? 0 : 1;
}
