#include "Vhazard_unit.h"
#include "tb_common.h"

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Testbench<Vhazard_unit> tb("hazard_unit");
    auto& top = tb.top;

    top.opcode_d = 0x33;
    top.rs1_d = top.rs2_d = top.rd_e = 0;
    top.ResultSrc_E = top.Redirect_E = top.CacheStall = top.FpDecodeStall = 0;
    top.SystemUsesRs1_D = top.SystemUsesRs2_D = 0;

    // Check both forwarding paths, including simultaneous matches and x0.
    auto forward = [&](int rs1, int rs2, int mem, int wb, bool write_m, bool write_w,
                       int expected_a, int expected_b) {
        top.rs1_e = rs1;
        top.rs2_e = rs2;
        top.rd_m = mem;
        top.rd_w = wb;
        top.RegWrite_M = write_m;
        top.RegWrite_W = write_w;
        tb.eval();
        tb.check(top.ForwardA_E, expected_a, "ForwardA_E");
        tb.check(top.ForwardB_E, expected_b, "ForwardB_E");
    };
    forward(5, 6, 5, 6, 1, 1, 2, 1);
    forward(6, 5, 5, 6, 1, 1, 1, 2);
    forward(5, 5, 5, 5, 1, 1, 2, 2);
    forward(5, 5, 5, 5, 0, 1, 1, 1);
    forward(0, 0, 0, 0, 1, 1, 0, 0);
    forward(5, 6, 5, 6, 0, 0, 0, 0);

    struct Decode {
        int opcode, rs1, rs2, rd, result_src;
        bool system_rs1, system_rs2, hazard;
    };
    const Decode cases[] = {
        {0x33, 5, 6, 5, 1, 0, 0, 1}, // ADD
        {0x23, 6, 5, 5, 1, 0, 0, 1}, // Store data
        {0x63, 6, 5, 5, 1, 0, 0, 1}, // Branch
        {0x13, 6, 5, 5, 1, 0, 0, 0}, // ADDI ignores rs2
        {0x03, 5, 6, 5, 1, 0, 0, 1}, // Load address
        {0x67, 5, 6, 5, 1, 0, 0, 1}, // JALR
        {0x6F, 5, 5, 5, 1, 0, 0, 0}, // JAL
        {0x73, 5, 6, 5, 1, 1, 0, 1}, // CSRRW
        {0x73, 5, 5, 5, 1, 0, 0, 0}, // CSRRWI
        {0x73, 6, 5, 5, 1, 1, 1, 1}, // SFENCE.VMA with rs2
        {0x73, 5, 6, 5, 1, 0, 1, 0}, // Only rs2 is used
        {0x73, 0, 0, 0, 1, 1, 1, 0}, // x0 cannot create a dependency
        {0x73, 5, 6, 5, 0, 1, 0, 0}  // Execute is not a load
    };
    for (const auto& c : cases) {
        top.opcode_d = c.opcode;
        top.rs1_d = c.rs1;
        top.rs2_d = c.rs2;
        top.rd_e = c.rd;
        top.ResultSrc_E = c.result_src;
        top.SystemUsesRs1_D = c.system_rs1;
        top.SystemUsesRs2_D = c.system_rs2;

        // A cache miss holds all stages. A redirect overrides a Decode stall.
        for (int i = 0; i < 8; i++) {
            top.CacheStall = (i >> 2) & 1;
            top.Redirect_E = (i >> 1) & 1;
            top.FpDecodeStall = i & 1;
            tb.eval();
            bool hold = top.CacheStall;
            bool redirect = !hold && top.Redirect_E;
            bool bubble = !hold && !redirect && (c.hazard || top.FpDecodeStall);
            tb.check(top.Stall_F, hold || bubble, "Stall_F");
            tb.check(top.Stall_D, hold || bubble, "Stall_D");
            tb.check(top.Stall_E, hold, "Stall_E");
            tb.check(top.Stall_M, hold, "Stall_M");
            tb.check(top.Stall_W, hold, "Stall_W");
            tb.check(top.Flush_D, redirect, "Flush_D");
            tb.check(top.Flush_E, redirect || bubble, "Flush_E");
        }
    }
    return tb.finish();
}
