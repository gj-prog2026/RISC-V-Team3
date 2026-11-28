// divsqrt_step_tb.cpp
#include <gtest/gtest.h>
#include <cmath>
#include <cstdint>
#include <memory>
#include <random>
#include "Vdivsqrt_step.h"
#include "verilated.h"

constexpr int      W_BITS = 27;                       // DIVSQRT_WIDTH
constexpr int      Q_BITS = 26;                       // QUOT_WIDTH
constexpr uint32_t MASK_W = (1u << W_BITS) - 1;
constexpr uint32_t MASK_Q = (1u << Q_BITS) - 1;
constexpr double   SCALE  = double(1u << 24);         // 24 fraction bits

// real value <-> 27-bit two's complement fixed point (sign, 2 int, 24 frac)
uint32_t to_fx(double v)   { return uint32_t(int64_t(std::llround(v * SCALE))) & MASK_W; }
int32_t  sext(uint32_t v)  { return (v & (1u << (W_BITS - 1))) ? int32_t(v | ~MASK_W) : int32_t(v); }
double   from_fx(uint32_t v) { return sext(v) / SCALE; }

class DivStepTest : public ::testing::Test {
protected:
    std::unique_ptr<Vdivsqrt_step> dut;
    void SetUp() override    { dut = std::make_unique<Vdivsqrt_step>(); }
    void TearDown() override { dut->final(); }

    // one combinational step
    void step(uint32_t& w, uint32_t d, uint32_t& q) {
        dut->partial_rem = w;
        dut->divisor     = d;
        dut->quotient    = q;
        dut->eval();
        w = dut->next_part_rem & MASK_W;
        q = dut->next_quot     & MASK_Q;
    }

    // full 26-step division of two 24-bit mantissas (1.23 format, hidden bit set)
    void check_div(uint32_t ma, uint32_t mb) {
        bool     pre = ma < mb;
        uint32_t d   = (mb << 1) & MASK_W;                       // {2'b00, m_b, 1'b0}
        uint32_t w   = pre ? ((ma << 1) & MASK_W) : ma;          // {2'b00,m_a,1'b0} : {3'b000,m_a}
        uint32_t q   = 0;
        for (int i = 0; i < Q_BITS; i++) step(w, d, q);

        // reference: Q = floor(x/d * 2^25), x = pre-shifted dividend
        uint64_t x     = pre ? 2ull * ma : ma;
        uint64_t num   = x << 25;
        uint64_t q_ref = num / mb;
        bool     s_ref = (num % mb) != 0;

        // sticky from corrected remainder
        uint32_t w_corr = (w & (1u << (W_BITS - 1))) ? ((w + d) & MASK_W) : w;
        bool     s_dut  = w_corr != 0;

        ASSERT_EQ(q, q_ref) << std::hex << "ma=0x" << ma << " mb=0x" << mb;
        ASSERT_EQ(s_dut, s_ref) << std::hex << "ma=0x" << ma << " mb=0x" << mb;
        ASSERT_TRUE(q >> (Q_BITS - 1)) << "leading 1 missing";  // quotient in [1,2)
    }
};

// 1.5 / 1.25 starting from w[0] = 0.75: q = 1,0,0,1 and w = 0.25, -0.75, -0.25, 0.75
TEST_F(DivStepTest, WorkedExample) {
    uint32_t w = to_fx(0.75), d = to_fx(1.25), q = 0;
    const double exp_w[] = {0.25, -0.75, -0.25, 0.75};
    const int    exp_q[] = {1, 0, 0, 1};
    for (int i = 0; i < 4; i++) {
        step(w, d, q);
        EXPECT_DOUBLE_EQ(from_fx(w), exp_w[i]) << "step " << i + 1;
        EXPECT_EQ(q & 1u, uint32_t(exp_q[i]))  << "step " << i + 1;
    }
    EXPECT_EQ(q, 0b1001u);
}

TEST_F(DivStepTest, ExactCases) {
    check_div(0x800000, 0x800000);   // 1.0 / 1.0
    check_div(0xC00000, 0x800000);   // 1.5 / 1.0
    check_div(0xFFFFFF, 0x800000);   // max / 1.0
    check_div(0x800000, 0xFFFFFF);   // 1.0 / max (pre-shift)
    check_div(0xC00000, 0xA00000);   // 1.5 / 1.25 = 1.2 (inexact)
    check_div(0xA00000, 0xC00000);   // 1.25 / 1.5 (pre-shift)
}

TEST_F(DivStepTest, Random) {
    std::mt19937 rng(12345);
    std::uniform_int_distribution<uint32_t> frac(0, 0x7FFFFF);
    for (int i = 0; i < 100000; i++)
        check_div(0x800000 | frac(rng), 0x800000 | frac(rng));
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    ::testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}