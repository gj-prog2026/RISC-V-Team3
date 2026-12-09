#include "Vifu.h"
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
    Vifu* top = new Vifu;

    // Initialise trace dump
    Verilated::traceEverOn(true);
    VerilatedVcdC* tfp = new VerilatedVcdC;
    top->trace(tfp, 99);
    tfp->open("ifu.vcd");

    const uint32_t reset_pc = 0xBFC00000;
    uint32_t expected_pc = reset_pc;

    // Expected instruction words from the supplied test ROM.
    // ROM addresses use Pc_F[8:0].
    const uint32_t words[8] = {
        0x00000013, 0x00100093, 0x00200113, 0x002081B3,
        0x00302023, 0x00002203, 0x0000006F, 0x00000013
    };

    // Initialise simulation inputs
    top->clk = 0;
    top->rst = 1;
    top->PcEnable_F = 0;
    top->Redirect_E = 0;
    top->PredNextPc_F = reset_pc;
    top->ActualNextPc_E = reset_pc;

    // Run simulation for 12 clock cycles
    for (i = 0; i < 12; i++) {
        top->rst = (i == 0 || i == 10);
        top->PcEnable_F = 1;
        top->Redirect_E = 0;
        top->PredNextPc_F = expected_pc + 4;
        top->ActualNextPc_E = reset_pc;

        switch (i) {
            case 0: // Reset with enable low
                top->PcEnable_F = 0;
                break;
            case 1: // Sequential fetch
                break;
            case 2: // Predicted taken branch
                top->PredNextPc_F = reset_pc + 0x10;
                break;
            case 3: // Hold PC during stall
                top->PcEnable_F = 0;
                break;
            case 4: // Redirect overrides prediction
                top->Redirect_E = 1;
                top->ActualNextPc_E = reset_pc + 8;
                break;
            case 5: // External enable controls whether redirect is accepted
                top->PcEnable_F = 0;
                top->Redirect_E = 1;
                top->ActualNextPc_E = reset_pc + 0x18;
                break;
            case 6: // Accept redirect when enabled
                top->Redirect_E = 1;
                top->ActualNextPc_E = reset_pc + 0x18;
                break;
            case 7: // Backward predicted jump
                top->PredNextPc_F = reset_pc + 4;
                break;
            case 8: // Fetch address at end of ROM
                top->PredNextPc_F = reset_pc + 0x1FC;
                break;
            case 9: // Low nine PC bits wrap to zero
                break;
            case 10: // Reset has priority over redirect and enable
                top->Redirect_E = 1;
                top->ActualNextPc_E = reset_pc + 0x18;
                break;
            case 11: // Sequential fetch after reset
                break;
            default:
                break;
        }

        for (clk = 0; clk < 2; clk++) {
            top->clk = clk;
            top->eval();
            tfp->dump(2*i + clk);

            if (clk == 1) {
                if (top->rst)
                    expected_pc = reset_pc;
                else if (top->PcEnable_F)
                    expected_pc = top->Redirect_E ? top->ActualNextPc_E
                                                  : top->PredNextPc_F;
            }

            if (i == 0 && clk == 0) continue;

            unsigned int address = expected_pc & 0x1FF;
            uint32_t expected_instr = (address < 32) ? words[address/4]
                                                     : 0x00000013;
            check(top->Pc_F == expected_pc, i, "Pc_F");
            check(top->PcPlus4_F == expected_pc + 4, i, "PcPlus4_F");
            check(top->Instr_F == expected_instr, i, "Instr_F");
        }

        if (Verilated::gotFinish() && i != 11) {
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
        std::cout << "PASS: all ifu tests passed." << std::endl;
    else
        std::cerr << "FAIL: " << failures << " checks failed." << std::endl;

    return (failures == 0) ? 0 : 1;
}
