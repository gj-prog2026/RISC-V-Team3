#include "gtest/gtest.h"
#include "Vtop.h"
#include "verilated.h"
#include "verilated_vcd_c.h"
#include <cstdio>
#include <cstdlib>
#include <string>

// Verilator 5 lets a VerilatedContext be traced only once, so every test gets its
// own context (VerilatedContext exists since Verilator 4.200). Older versions fall
// back to the shared global context, where tracing each new model works.
#if defined(VERILATOR_VERSION_INTEGER) && VERILATOR_VERSION_INTEGER >= 4200000
#define TOP_TB_PER_TEST_CONTEXT 1
#endif

static int    g_argc = 0;     // command line (after GoogleTest removes its flags),
static char** g_argv = nullptr;   // kept so each context sees the +plusargs
static uint32_t expected_a0 = 0;
static int max_cycles  = 100000;
static int hold_cycles = 100;

static std::string hex32(uint32_t v) {
    char buf[16];
    std::snprintf(buf, sizeof(buf), "0x%08X", v);
    return buf;
}

class TopTest : public ::testing::Test {
protected:
#ifdef TOP_TB_PER_TEST_CONTEXT
    VerilatedContext* ctx = nullptr;
#endif
    Vtop* top = nullptr;
    VerilatedVcdC* tfp = nullptr;
    uint64_t ticks = 0;

    void SetUp() override {
#ifdef TOP_TB_PER_TEST_CONTEXT
        ctx = new VerilatedContext;
        ctx->commandArgs(g_argc, g_argv);
        ctx->traceEverOn(true);
        top = new Vtop{ctx};
#else
        top = new Vtop;
#endif
        tfp = new VerilatedVcdC;
        top->trace(tfp, 99);
        std::string name = ::testing::UnitTest::GetInstance()->current_test_info()->name();
        tfp->open(("top_" + name + ".vcd").c_str());

        // reset for 2 clock cycles
        top->clk = 0;
        top->rst = 1;
        for (int i = 0; i < 2; i++) tick();
        top->rst = 0;
    }

    void TearDown() override {
        top->final();
        tfp->close();
        delete tfp;
        delete top;
#ifdef TOP_TB_PER_TEST_CONTEXT
        delete ctx;
#endif
    }

    // one clock cycle: rising edge, then falling edge (regfile writes on the falling edge)
    void tick() {
        top->clk = 1; top->eval(); tfp->dump(ticks++);
        top->clk = 0; top->eval(); tfp->dump(ticks++);
    }

    // returns the cycle at which a0 first equals expected, or -1 if it never does
    // (counted the same way as the old testbench, so cycle numbers are comparable)
    int runUntilExpected() {
        for (int cycle = 0; cycle < max_cycles; cycle++) {
            tick();
            if (top->a0 == expected_a0) return cycle;
        }
        return -1;
    }
};

TEST_F(TopTest, ReachesExpectedA0) {
    int cycle = runUntilExpected();
    ASSERT_GE(cycle, 0) << "a0 = " << hex32(top->a0) << ", expected " << hex32(expected_a0)
                        << " within " << max_cycles << " cycles";
    std::printf("  a0 = %s after %d cycles\n", hex32(top->a0).c_str(), cycle);
    RecordProperty("cycles", cycle);
}

TEST_F(TopTest, A0StaysAtExpected) {
    if (hold_cycles == 0) GTEST_SKIP() << "hold check disabled";
    int cycle = runUntilExpected();
    ASSERT_GE(cycle, 0) << "a0 never reached " << hex32(expected_a0);
    for (int i = 1; i <= hold_cycles; i++) {
        tick();
        ASSERT_EQ(top->a0, expected_a0) << "a0 changed to " << hex32(top->a0) << " " << i
                                        << " cycles after first matching at cycle " << cycle;
    }
}

int main(int argc, char** argv) {
    testing::InitGoogleTest(&argc, argv);   // removes --gtest_* flags from argv
    Verilated::commandArgs(argc, argv);
    g_argc = argc;
    g_argv = argv;
    if (argc < 2) {
        std::printf("usage: %s <expected a0 (hex)> [max cycles] [hold cycles]\n", argv[0]);
        return 2;
    }
    expected_a0 = std::strtoul(argv[1], nullptr, 16);
    if (argc > 2) max_cycles  = std::atoi(argv[2]);
    if (argc > 3) hold_cycles = std::atoi(argv[3]);

    Verilated::traceEverOn(true);
    return RUN_ALL_TESTS();
}