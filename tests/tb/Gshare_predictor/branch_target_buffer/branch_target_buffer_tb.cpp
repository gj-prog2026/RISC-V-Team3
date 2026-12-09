#include "Vbranch_target_buffer.h"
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
    Vbranch_target_buffer* top = new Vbranch_target_buffer;

    // Initialise trace dump
    Verilated::traceEverOn(true);
    VerilatedVcdC* tfp = new VerilatedVcdC;
    top->trace(tfp, 99);
    tfp->open("branch_target_buffer.vcd");

    const uint32_t branch_pc = 0x114;
    const uint32_t alias_pc = 0x1114;
    const uint32_t other_pc = 0x118;

    // Expected BTB contents (software reference).
    bool valid[32] = {};
    uint32_t tag[32] = {};
    uint32_t target[32] = {};
    bool conditional[32] = {};

    // Initialise simulation inputs
    top->clk = 0;
    top->rst = 1;
    top->Pc_F = 0;
    top->Pc_E = 0;
    top->UpdateValid_E = 0;
    top->Target_E = 0;
    top->Branch_E = 0;

    // Run simulation for 80 clock cycles
    for (i = 0; i < 80; i++) {
        top->rst = (i == 0 || i == 12 || i == 47);
        top->Pc_F = branch_pc;
        top->Pc_E = branch_pc;
        top->UpdateValid_E = 0;
        top->Target_E = 0x200;
        top->Branch_E = 1;

        switch (i) {
            case 1: // Cold miss, then insert conditional branch
                top->UpdateValid_E = 1;
                break;
            case 2: // Invalid update must not change stored data
                top->Target_E = 0x240;
                top->Branch_E = 0;
                break;
            case 4: // Same index, different full tag (25 bits required)
                top->Pc_F = alias_pc;
                top->Pc_E = alias_pc;
                top->Target_E = 0x1800;
                top->Branch_E = 0;
                top->UpdateValid_E = 1;
                break;
            case 5: // Original entry was evicted
                break;
            case 6: // Update indirect/unconditional target
                top->Pc_F = alias_pc;
                top->Pc_E = alias_pc;
                top->Target_E = 0x1900;
                top->Branch_E = 0;
                top->UpdateValid_E = 1;
                break;
            case 7:
                top->Pc_F = alias_pc;
                break;
            case 8: // Different Fetch and Execute indices
                top->Pc_F = alias_pc;
                top->Pc_E = other_pc;
                top->Target_E = 0x300;
                top->UpdateValid_E = 1;
                break;
            case 9:
                top->Pc_F = alias_pc;
                break;
            case 10:
                top->Pc_F = other_pc;
                break;
            case 11:
                top->Pc_F = alias_pc + 0x1000;
                break;
            case 12: // Reset has priority over a valid update
                top->UpdateValid_E = 1;
                break;
            case 13:
                top->Pc_F = alias_pc;
                break;
            case 14:
                top->Pc_F = other_pc;
                break;
            default:
                break;
        }

        if (i >= 15 && i <= 46) {
            // Fill and check all 32 BTB entries, including index 31.
            top->Pc_F = 0x2000 + 4*(i - 15);
            top->Pc_E = top->Pc_F;
            top->UpdateValid_E = 1;
            top->Target_E = 0x3000 + 4*(i - 15);
            top->Branch_E = (i % 2 == 0);
        }
        else if (i >= 48) {
            // Verify that reset cleared all 32 valid bits.
            top->Pc_F = 0x2000 + 4*(i - 48);
        }

        for (clk = 0; clk < 2; clk++) {
            top->clk = clk;
            top->eval();
            tfp->dump(2*i + clk);

            if (clk == 1) {
                if (top->rst) {
                    for (int j = 0; j < 32; j++)
                        valid[j] = false;
                }
                else if (top->UpdateValid_E) {
                    unsigned int index = (top->Pc_E >> 2) & 31;
                    valid[index] = true;
                    tag[index] = top->Pc_E >> 7;
                    target[index] = top->Target_E;
                    conditional[index] = top->Branch_E;
                }
            }

            // Do not check uninitialised outputs before the first reset edge.
            if (i == 0 && clk == 0) continue;

            unsigned int index = (top->Pc_F >> 2) & 31;
            bool hit = valid[index] && (tag[index] == (top->Pc_F >> 7));
            check(top->BTBHit_F == hit, i, "BTBHit_F");
            check(top->BTBTarget_F == (hit ? target[index] : 0),
                  i, "BTBTarget_F");
            check(top->BTBConditional_F == (hit && conditional[index]),
                  i, "BTBConditional_F");
        }

        if (Verilated::gotFinish() && i != 79) {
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
        std::cout << "PASS: all branch_target_buffer tests passed." << std::endl;
    else
        std::cerr << "FAIL: " << failures << " checks failed." << std::endl;

    return (failures == 0) ? 0 : 1;
}
