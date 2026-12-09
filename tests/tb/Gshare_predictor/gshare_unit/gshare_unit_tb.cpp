#include "Vgshare_unit.h"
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
    Vgshare_unit* top = new Vgshare_unit;

    // Initialise trace dump
    Verilated::traceEverOn(true);
    VerilatedVcdC* tfp = new VerilatedVcdC;
    top->trace(tfp, 99);
    tfp->open("gshare_unit.vcd");

    const uint32_t branch_pc = 0x114;
    const uint32_t alias_pc = 0x1114;
    const uint32_t jump_pc = 0x118;
    const uint32_t jalr_pc = 0x11C;
    const uint32_t other_pc = 0x120;

    // Expected Gshare and BTB contents (software reference).
    unsigned int ghr = 0;
    unsigned int pht[32] = {};
    bool valid[32] = {};
    uint32_t tag[32] = {};
    uint32_t target[32] = {};
    bool conditional[32] = {};
    unsigned int saved_index = 0;
    uint32_t saved_next_pc = 0;

    // Run simulation for 31 clock cycles
    for (i = 0; i < 31; i++) {
        // Default to a correctly predicted sequential instruction.
        top->rst = (i == 0 || i == 29);
        top->Pc_F = branch_pc;
        top->ResolveValid_E = 1;
        top->Branch_E = 0;
        top->Jump_E = 0;
        top->Jalr_E = 0;
        top->PcSrc_E = 0;
        top->Pc_E = branch_pc;
        top->PcTarget_E = 0x200;
        top->AluResult_E = 0;
        top->PredNextPc_E = branch_pc + 4;

        switch (i) {
            case 1: // A not-taken branch still allocates a conditional BTB entry
                top->Pc_F = other_pc;
                top->Pc_E = other_pc;
                top->Branch_E = 1;
                top->PredNextPc_E = other_pc + 4;
                break;
            case 10: // Gshare predicts taken, but a different tag must miss
                top->Pc_F = alias_pc;
                break;
            case 11: // An older branch changes the GHR as branch_pc is fetched
                top->Pc_E = other_pc;
                top->Branch_E = 1;
                top->PredNextPc_E = other_pc + 4;
                break;
            case 12: // Probe the saved counter before Execute (10)
            case 14: // Probe it again after Execute (01), compensating for the new GHR
                top->Pc_F = 0x100 + ((saved_index ^ ghr) << 2);
                top->ResolveValid_E = 0;
                break;
            case 13: // Predicted taken, actually not taken
                top->Branch_E = 1;
                top->PredNextPc_E = saved_next_pc;
                break;
            case 15: // Cold JAL, then a hit even though Gshare predicts not taken
            case 16:
                top->Pc_F = jump_pc;
                top->Pc_E = jump_pc;
                top->Jump_E = 1;
                top->PcSrc_E = 1;
                top->PcTarget_E = 0x300;
                top->PredNextPc_E = (i == 15) ? jump_pc + 4 : 0x300;
                break;
            case 17: // JALR clears bit 0 of the ALU result
            case 18: // Hold a changed target for two cycles without training
            case 19:
            case 20: // Same direction, wrong target: redirect and replace it
            case 21: // Correct target: no redirect
                top->Pc_F = jalr_pc;
                top->Pc_E = jalr_pc;
                top->Jalr_E = 1;
                top->PcSrc_E = 2;
                top->ResolveValid_E = (i != 18 && i != 19);
                top->AluResult_E = (i == 17) ? 0x401 : 0x501;
                top->PredNextPc_E = (i == 17) ? jalr_pc + 4 : 0x400;
                if (i == 21) top->PredNextPc_E = 0x500;
                break;
            case 22: // Stale prediction on a sequential instruction
                top->Pc_F = jump_pc;
                top->Pc_E = jump_pc;
                top->PredNextPc_E = 0x300;
                break;
            case 26: // Correctly predicted taken branch: train without redirect
                top->Branch_E = 1;
                top->PcSrc_E = 1;
                top->PredNextPc_E = 0x200;
                break;
            case 27: // Replace the conditional entry with an unconditional jump
                top->Pc_E = alias_pc;
                top->Jump_E = 1;
                top->PcSrc_E = 1;
                top->PcTarget_E = 0x600;
                top->PredNextPc_E = alias_pc + 4;
                break;
            case 28: // Fetch the replacement
                top->Pc_F = alias_pc;
                break;
            case 29: // Reset overrides a valid update and suppresses redirect
                top->Pc_F = alias_pc;
                top->Branch_E = 1;
                top->PcSrc_E = 1;
                break;
            default:
                break;
        }

        if (i >= 2 && i <= 9) {
            // Stall twice, then train taken branches until the GHR is full.
            top->ResolveValid_E = (i >= 4);
            top->Branch_E = 1;
            top->PcSrc_E = 1;
        }
        else if (i >= 23 && i <= 25) {
            // Train a taken branch while the Fetch PC is elsewhere.
            top->Pc_F = jump_pc;
            top->Branch_E = 1;
            top->PcSrc_E = 1;
        }

        top->PHT_Index_E = ((top->Pc_E >> 2) & 31) ^ ghr;
        if (i == 13) top->PHT_Index_E = saved_index;

        bool taken = top->Jump_E || top->Jalr_E || (top->Branch_E && top->PcSrc_E == 1);
        uint32_t destination = top->Jalr_E ? (top->AluResult_E & ~1u) : top->PcTarget_E;
        uint32_t next_pc = taken ? destination : top->Pc_E + 4;
        bool redirect = !top->rst && top->ResolveValid_E && (top->PredNextPc_E != next_pc);

        for (clk = 0; clk < 2; clk++) {
            top->clk = clk;
            top->eval();
            tfp->dump(2*i + clk);

            if (clk == 1) {
                if (top->rst) {
                    ghr = 0;
                    for (int j = 0; j < 32; j++) {
                        pht[j] = 1;
                        valid[j] = false;
                    }
                }
                else if (top->ResolveValid_E) {
                    if (top->Branch_E) {
                        unsigned int index = top->PHT_Index_E;
                        if (taken && pht[index] < 3) pht[index]++;
                        if (!taken && pht[index] > 0) pht[index]--;
                        ghr = ((ghr << 1) | taken) & 31;
                    }
                    if (top->Branch_E || top->Jump_E || top->Jalr_E) {
                        unsigned int index = (top->Pc_E >> 2) & 31;
                        valid[index] = true;
                        tag[index] = top->Pc_E >> 7;
                        target[index] = destination;
                        conditional[index] = top->Branch_E;
                    }
                }
            }

            if (i == 0 && clk == 0) continue;

            unsigned int index = (top->Pc_F >> 2) & 31;
            unsigned int pht_index = index ^ ghr;
            bool direction = pht[pht_index] >= 2;
            bool hit = valid[index] && (tag[index] == (top->Pc_F >> 7));
            bool predict_taken = hit && (!conditional[index] || direction);
            uint32_t predicted_pc = predict_taken ? target[index] : top->Pc_F + 4;

            check(top->PHT_Index_F == pht_index, i, "PHT_Index_F");
            check(top->GshareTaken_F == direction, i, "GshareTaken_F");
            check(top->BTBHit_F == hit, i, "BTBHit_F");
            check(top->BTBTarget_F == (hit ? target[index] : 0), i, "BTBTarget_F");
            check(top->PredTaken_F == predict_taken, i, "PredTaken_F");
            check(top->PredNextPc_F == predicted_pc, i, "PredNextPc_F");
            check(top->ActualTaken_E == taken, i, "ActualTaken_E");
            check(top->ActualNextPc_E == next_pc, i, "ActualNextPc_E");
            check(top->Redirect_E == redirect, i, "Redirect_E");

            if (i == 11 && clk == 0) {
                saved_index = top->PHT_Index_F;
                saved_next_pc = top->PredNextPc_F;
            }
        }

        if (Verilated::gotFinish() && i != 30) {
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
        std::cout << "PASS: all gshare_unit tests passed." << std::endl;
    else
        std::cerr << "FAIL: " << failures << " checks failed." << std::endl;

    return (failures == 0) ? 0 : 1;
}
