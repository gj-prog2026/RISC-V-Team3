// divsqrt_step_tb.cpp
#include <gtest/gtest.h>
#include <cmath>
#include <cstdint>
#include <memory>
#include <random>
#include <sstream>
#include "Vdivsqrt_step.h"
#include "verilated.h"

constexpr int      W_BITS = 29;                       // DIVSQRT_WIDTH
constexpr int      Q_BITS = 26;                       // QUOT_WIDTH
constexpr uint32_t MASK_W = (1u << W_BITS) - 1;
constexpr uint32_t MASK_Q = (1u << Q_BITS) - 1;
constexpr uint32_t SIGN_W = 1u << (W_BITS - 1);
constexpr uint32_t MASK0  = 1u << (Q_BITS - 1);       // first mask: bit 25 (weight 2^0)
constexpr double   SCALE  = double(1u << 25);         // 25 fraction bits

// real value <-> 29-bit two's complement fixed point (sign, 3 int, 25 frac)
uint32_t to_fx(double v)     { return uint32_t(int64_t(std::llround(v * SCALE))) & MASK_W; }
int32_t  sext(uint32_t v)    { return (v & SIGN_W) ? int32_t(v | ~MASK_W) : int32_t(v); }
double   from_fx(uint32_t v) { return sext(v) / SCALE; }

uint64_t isqrt(uint64_t n) {
    uint64_t r = uint64_t(std::sqrt((long double)n));
    while (r * r > n) r--;
    while ((r + 1) * (r + 1) <= n) r++;
    return r;
}

class StepTest : public ::testing::Test {
protected:
    std::unique_ptr<Vdivsqrt_step> dut;
    void SetUp() override    { dut = std::make_unique<Vdivsqrt_step>(); }
    void TearDown() override { dut->final(); }

    // one combinational step
    void step(uint32_t& w, uint32_t d, uint32_t& q, uint32_t& mask, bool is_sqrt) {
        dut->partial_rem = w;
        dut->divisor     = d;
        dut->quotient    = q;
        dut->mask        = mask;
        dut->is_sqrt     = is_sqrt;
        dut->eval();
        w    = dut->next_part_rem & MASK_W;
        q    = dut->next_quot     & MASK_Q;
        mask = dut->next_mask     & MASK_Q;
    }

    // start value: (pre-shifted operand) / 2, same for div and sqrt
    static uint32_t w0(uint32_t ma, bool pre) {
        return pre ? (ma << 2) & MASK_W        // {3'b000,  m_a, 2'b00}
                   : (ma << 1) & MASK_W;       // {4'b0000, m_a, 1'b0}
    }

    // full 26-step division of two 24-bit mantissas (1.23, hidden bit set)
    void check_div(uint32_t ma, uint32_t mb) {
        bool     pre  = ma < mb;
        uint32_t d    = (mb << 2) & MASK_W;   // {3'b000, m_b, 2'b00}
        uint32_t w    = w0(ma, pre);
        uint32_t q    = 0, mask = MASK0;
        for (int i = 0; i < Q_BITS; i++) step(w, d, q, mask, false);

        // reference: Q = floor(x/d * 2^25), x = pre-shifted dividend
        uint64_t x     = pre ? 2ull * ma : ma;
        uint64_t num   = x << 25;
        uint64_t q_ref = num / mb;
        bool     s_ref = (num % mb) != 0;

        // sticky from corrected remainder (as divsqrt_post does it)
        uint32_t w_corr = (w & SIGN_W) ? ((w + d) & MASK_W) : w;
        bool     s_dut  = w_corr != 0;

        std::ostringstream ctx;
        ctx << std::hex << "div ma=0x" << ma << " mb=0x" << mb;
        ASSERT_EQ(q, q_ref) << ctx.str();
        ASSERT_EQ(s_dut, s_ref) << ctx.str();
        ASSERT_TRUE(q & MASK0) << "leading 1 missing, " << ctx.str();
        ASSERT_EQ(mask, 0u) << "mask not fully shifted out, " << ctx.str();
    }

    // full 26-step sqrt of a 24-bit mantissa; odd = exponent was odd (pre-shift)
    void check_sqrt(uint32_t ma, bool odd) {
        uint32_t w = w0(ma, odd);
        uint32_t q = 0, mask = MASK0;
        uint32_t d = 0x1ABCDEF & MASK_W;         // junk divisor: must be ignored
        for (int i = 0; i < Q_BITS; i++) {
            step(w, d, q, mask, true);
            ASSERT_FALSE(w & SIGN_W) << "sqrt remainder went negative at step " << i;
        }

        // reference: Q = floor(sqrt(x) * 2^25), x = radicand (value X / 2^23)
        // sqrt(X / 2^23) * 2^25 = sqrt(X * 2^27)
        uint64_t X     = odd ? 2ull * ma : ma;
        uint64_t n     = X << 27;
        uint64_t q_ref = isqrt(n);
        bool     s_ref = q_ref * q_ref != n;

        std::ostringstream ctx;
        ctx << std::hex << "sqrt ma=0x" << ma << " odd=" << odd;
        ASSERT_EQ(q, q_ref) << ctx.str();
        ASSERT_EQ(w != 0, s_ref) << ctx.str();    // restoring: remainder never negative
        ASSERT_TRUE(q & MASK0) << "leading 1 missing, " << ctx.str();
    }
};

// ----------------------------- div -----------------------------

// 1.5 / 1.25 starting from w[0] = 0.75: q = 1,0,0,1 and w = 0.25, -0.75, -0.25, 0.75
TEST_F(StepTest, DivWorkedExample) {
    uint32_t w = to_fx(0.75), d = to_fx(1.25), q = 0, mask = MASK0;
    const double exp_w[] = {0.25, -0.75, -0.25, 0.75};
    const int    exp_q[] = {1, 0, 0, 1};
    for (int i = 0; i < 4; i++) {
        step(w, d, q, mask, false);
        EXPECT_DOUBLE_EQ(from_fx(w), exp_w[i])                    << "step " << i + 1;
        EXPECT_EQ((q >> (Q_BITS - 1 - i)) & 1u, uint32_t(exp_q[i])) << "step " << i + 1;
    }
    EXPECT_EQ(q, 0b1001u << (Q_BITS - 4));
}

TEST_F(StepTest, DivExactCases) {
    check_div(0x800000, 0x800000);   // 1.0 / 1.0
    check_div(0xC00000, 0x800000);   // 1.5 / 1.0
    check_div(0xFFFFFF, 0x800000);   // max / 1.0
    check_div(0x800000, 0xFFFFFF);   // 1.0 / max (pre-shift)
    check_div(0xC00000, 0xA00000);   // 1.5 / 1.25 = 1.2 (inexact)
    check_div(0xA00000, 0xC00000);   // 1.25 / 1.5 (pre-shift)
}

TEST_F(StepTest, DivRandom) {
    std::mt19937 rng(12345);
    std::uniform_int_distribution<uint32_t> frac(0, 0x7FFFFF);
    for (int i = 0; i < 100000; i++)
        check_div(0x800000 | frac(rng), 0x800000 | frac(rng));
}

// ----------------------------- sqrt ----------------------------

// sqrt(2): radicand 1.0 with odd exponent -> x = 2.0, Q = 1.0110101...
TEST_F(StepTest, SqrtTwoFirstBits) {
    uint32_t w = w0(0x800000, true), q = 0, mask = MASK0;
    const int exp_q[] = {1, 0, 1, 1, 0, 1, 0};   // 1.011010...
    for (int i = 0; i < 7; i++) {
        step(w, 0, q, mask, true);
        EXPECT_EQ((q >> (Q_BITS - 1 - i)) & 1u, uint32_t(exp_q[i])) << "step " << i + 1;
    }
}

TEST_F(StepTest, SqrtExactCases) {
    check_sqrt(0x800000, false);   // sqrt(1.0) = 1      exact
    check_sqrt(0x800000, true);    // sqrt(2.0)          inexact
    check_sqrt(0x900000, false);   // sqrt(1.125)
    check_sqrt(0xC40000, true);    // sqrt(2 * 1.53125) = sqrt(3.0625) = 1.75 exact
    check_sqrt(0xFFFFFF, false);   // just under 2
    check_sqrt(0xFFFFFF, true);    // just under 4
}

TEST_F(StepTest, SqrtRandom) {
    std::mt19937 rng(777);
    std::uniform_int_distribution<uint32_t> frac(0, 0x7FFFFF);
    for (int i = 0; i < 100000; i++)
        check_sqrt(0x800000 | frac(rng), (i & 1) != 0);
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    ::testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}