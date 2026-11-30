#include "Vfpu_arbiter.h"
#include "gtest/gtest.h"
#include "verilated.h"

#include <cstdint>
#include <random>

Vfpu_arbiter* top;
constexpr int N = 4;

class TestArbiter : public ::testing::Test {
public:
    void SetUp() override {
        top->valid_i     = 0;
        top->out_ready_i = 0;
        top->rst = 1;
        tick(); tick();
        top->rst = 0;
        top->eval();
    }

    void tick() {
        top->clk = 0; top->eval();
        top->clk = 1; top->eval();
    }

    // apply inputs and check every output for this cycle, then clock
    void step(uint8_t valid, bool ready, uint8_t exp_grant) {
        top->valid_i     = valid;
        top->out_ready_i = ready;
        top->eval();
        EXPECT_EQ(int(top->grant_o), int(exp_grant))
            << "valid=" << int(valid) << " ready=" << ready;
        EXPECT_EQ(bool(top->out_valid_o), exp_grant != 0);
        EXPECT_EQ(int(top->ready_o), ready ? int(exp_grant) : 0);
        tick();
    }
};

// ---------------- basics ----------------
TEST_F(TestArbiter, IdleGrantsNothing) {
    step(0b0000, 1, 0b0000);
    step(0b0000, 0, 0b0000);
}

TEST_F(TestArbiter, SingleRequester) {
    for (int i = 0; i < 4; i++) step(0b0100, 1, 0b0100);
}

// ---------------- round-robin order ----------------
TEST_F(TestArbiter, AllValidRotates) {
    const uint8_t order[] = {0b0001, 0b0010, 0b0100, 0b1000, 0b0001, 0b0010};
    for (uint8_t g : order) step(0b1111, 1, g);
}

TEST_F(TestArbiter, SkipsInvalid) {
    const uint8_t order[] = {0b0001, 0b0100, 0b0001, 0b0100};
    for (uint8_t g : order) step(0b0101, 1, g);
}

TEST_F(TestArbiter, DropOutIsSkipped) {
    step(0b1111, 1, 0b0001);   // 0 wins, search now starts at 1
    step(0b1101, 1, 0b0100);   // 1 dropped out -> skipped, 2 wins
    step(0b1111, 1, 0b1000);   // 3
    step(0b1111, 1, 0b0001);   // wraps to 0
}

// ---------------- stalls ----------------
TEST_F(TestArbiter, StallHoldsGrant) {
    for (int i = 0; i < 3; i++) step(0b0110, 0, 0b0010);   // 1 waits, nobody gets ready
    step(0b0110, 1, 0b0010);                               // 1 transfers
    step(0b0100, 1, 0b0100);                               // then 2
    step(0b0000, 1, 0b0000);
}

TEST_F(TestArbiter, StallLocksAgainstNewRequester) {
    step(0b0100, 0, 0b0100);   // 2 granted, core not ready
    step(0b0110, 0, 0b0100);   // 1 appears ahead in search order: grant must NOT move
    step(0b0110, 0, 0b0100);
    step(0b0110, 1, 0b0100);   // 2 transfers
    step(0b0010, 1, 0b0010);   // then 1
}

// ---------------- random vs C++ model ----------------
// units behave like the real ones: once valid, they stay valid until their handshake
TEST_F(TestArbiter, RandomAgainstModel) {
    std::mt19937 rng(42);
    uint8_t valid = 0;
    int ptr = 0;
    int waits[N] = {0};        // handshakes by others while this unit was waiting

    for (int cycle = 0; cycle < 20000; cycle++) {
        valid |= (rng() & rng()) & 0xF;   // new results arrive (~25% per unit per cycle)
        bool ready = rng() & 1;

        // model: first valid at or after ptr
        uint8_t g = 0; int w = 0;
        for (int k = 0; k < N; k++) {
            int idx = (ptr + k) % N;
            if ((valid >> idx) & 1) { g = 1u << idx; w = idx; break; }
        }

        top->valid_i     = valid;
        top->out_ready_i = ready;
        top->eval();
        ASSERT_EQ(int(top->grant_o), int(g)) << "cycle " << cycle;
        ASSERT_EQ(bool(top->out_valid_o), g != 0);
        ASSERT_EQ(int(top->ready_o), ready ? int(g) : 0);
        tick();

        if (g && ready) {
            // fairness: no waiting unit sees more than N-1 others go before it
            for (int i = 0; i < N; i++)
                if (i != w && ((valid >> i) & 1)) { waits[i]++; EXPECT_LE(waits[i], N - 1) << "unit " << i; }
            waits[w] = 0;
            valid &= ~g;              // winner handed over its result
            ptr = (w + 1) % N;
        } else if (g) {
            ptr = w;                  // stalled: lock on the winner
        }
    }
}

int main(int argc, char **argv) {
    top = new Vfpu_arbiter;
    testing::InitGoogleTest(&argc, argv);
    int res = RUN_ALL_TESTS();
    top->final();
    delete top;
    return res;
}