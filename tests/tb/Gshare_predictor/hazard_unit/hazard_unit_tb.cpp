#include "Vhazard_unit.h"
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

    Verilated::commandArgs(argc, argv);
    Vhazard_unit* top = new Vhazard_unit;

    // Initialise trace dump
    Verilated::traceEverOn(true);
    VerilatedVcdC* tfp = new VerilatedVcdC;
    top->trace(tfp, 99);
    tfp->open("hazard_unit.vcd");

    // This module is combinational: there is no clk or rst input.
    // Run one evaluation per test case.
    for (i = 0; i < 19; i++) {
        // Initialise simulation inputs for each case
        top->opcode_d = 0x33;
        top->rs1_d = 0;
        top->rs2_d = 0;
        top->rs1_e = 0;
        top->rs2_e = 0;
        top->rd_e = 0;
        top->rd_m = 0;
        top->rd_w = 0;
        top->RegWrite_M = 0;
        top->RegWrite_W = 0;
        top->ResultSrc_E = 0;
        top->Redirect_E = 0;
        top->CacheStall = 0;

        unsigned int expected_a = 0;
        unsigned int expected_b = 0;
        bool expected_stall_fd = false;
        bool expected_stall_emw = false;
        bool expected_flush_d = false;
        bool expected_flush_e = false;

        switch (i) {
            case 0: // No hazard
                break;
            case 1: // Memory -> operand A
                top->rs1_e = 5;
                top->rd_m = 5;
                top->RegWrite_M = 1;
                expected_a = 2;
                break;
            case 2: // Writeback -> operand A
                top->rs1_e = 5;
                top->rd_w = 5;
                top->RegWrite_W = 1;
                expected_a = 1;
                break;
            case 3: // Memory forwarding has priority over Writeback
                top->rs1_e = 5;
                top->rs2_e = 5;
                top->rd_m = 5;
                top->rd_w = 5;
                top->RegWrite_M = 1;
                top->RegWrite_W = 1;
                expected_a = 2;
                expected_b = 2;
                break;
            case 4: // Independent A/B forwarding sources
                top->rs1_e = 5;
                top->rs2_e = 6;
                top->rd_m = 5;
                top->rd_w = 6;
                top->RegWrite_M = 1;
                top->RegWrite_W = 1;
                expected_a = 2;
                expected_b = 1;
                break;
            case 5: // Never forward x0
                top->RegWrite_M = 1;
                top->RegWrite_W = 1;
                break;
            case 6: // RegWrite must be asserted
                top->rs1_e = 5;
                top->rs2_e = 6;
                top->rd_m = 5;
                top->rd_w = 6;
                break;
            case 7: // Load-use dependency through rs1
                top->ResultSrc_E = 1;
                top->rd_e = 5;
                top->rs1_d = 5;
                expected_stall_fd = true;
                expected_flush_e = true;
                break;
            case 8: // Store uses rs2
                top->opcode_d = 0x23;
                top->ResultSrc_E = 1;
                top->rd_e = 5;
                top->rs2_d = 5;
                expected_stall_fd = true;
                expected_flush_e = true;
                break;
            case 9: // Conditional branch uses rs2
                top->opcode_d = 0x63;
                top->ResultSrc_E = 1;
                top->rd_e = 5;
                top->rs2_d = 5;
                expected_stall_fd = true;
                expected_flush_e = true;
                break;
            case 10: // ADDI does not use rs2
                top->opcode_d = 0x13;
                top->ResultSrc_E = 1;
                top->rd_e = 5;
                top->rs2_d = 5;
                break;
            case 11: // JALR uses rs1
                top->opcode_d = 0x67;
                top->ResultSrc_E = 1;
                top->rd_e = 5;
                top->rs1_d = 5;
                expected_stall_fd = true;
                expected_flush_e = true;
                break;
            case 12: // JAL does not read rs1 or rs2
                top->opcode_d = 0x6F;
                top->ResultSrc_E = 1;
                top->rd_e = 5;
                top->rs1_d = 5;
                top->rs2_d = 5;
                break;
            case 13: // Load to x0 cannot create a RAW dependency
                top->ResultSrc_E = 1;
                break;
            case 14: // Matching registers but EX is not a load
                top->rd_e = 5;
                top->rs1_d = 5;
                break;
            case 15: // Misprediction: flush both younger stages
                top->Redirect_E = 1;
                expected_flush_d = true;
                expected_flush_e = true;
                break;
            case 16: // Redirect wins over load-use stall
                top->Redirect_E = 1;
                top->ResultSrc_E = 1;
                top->rd_e = 5;
                top->rs1_d = 5;
                expected_flush_d = true;
                expected_flush_e = true;
                break;
            case 17: // Cache stall holds all pipeline stages
                top->CacheStall = 1;
                expected_stall_fd = true;
                expected_stall_emw = true;
                break;
            case 18: // Cache stall wins over redirect and load-use hazard
                top->CacheStall = 1;
                top->Redirect_E = 1;
                top->ResultSrc_E = 1;
                top->rd_e = 5;
                top->rs1_d = 5;
                expected_stall_fd = true;
                expected_stall_emw = true;
                break;
            default:
                break;
        }

        top->eval();
        tfp->dump(i);

        check(top->ForwardA_E == expected_a, i, "ForwardA_E");
        check(top->ForwardB_E == expected_b, i, "ForwardB_E");
        check(top->Stall_F == expected_stall_fd, i, "Stall_F");
        check(top->Stall_D == expected_stall_fd, i, "Stall_D");
        check(top->Stall_E == expected_stall_emw, i, "Stall_E");
        check(top->Stall_M == expected_stall_emw, i, "Stall_M");
        check(top->Stall_W == expected_stall_emw, i, "Stall_W");
        check(top->Flush_D == expected_flush_d, i, "Flush_D");
        check(top->Flush_E == expected_flush_e, i, "Flush_E");

        if (Verilated::gotFinish() && i != 18) {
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
        std::cout << "PASS: all hazard_unit tests passed." << std::endl;
    else
        std::cerr << "FAIL: " << failures << " checks failed." << std::endl;

    return (failures == 0) ? 0 : 1;
}
