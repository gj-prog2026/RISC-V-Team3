// divsqrt_post_tb.cpp
#include <gtest/gtest.h>
#include <cstdint>
#include <memory>
#include <random>
#include "Vdivsqrt_post.h"
#include "verilated.h"

constexpr int      W_BITS   = 29;                    // DIVSQRT_WIDTH
constexpr int      Q_BITS   = 26;                    // QUOT_WIDTH
constexpr int      E_BITS   = 10;                    // EXP_SIGN_WIDTH
constexpr uint32_t MASK_W   = (1u << W_BITS) - 1;
constexpr uint32_t MASK_Q   = (1u << Q_BITS) - 1;
constexpr uint32_t MASK_E   = (1u << E_BITS) - 1;
constexpr uint32_t MASK_M   = 0xFFFFFF;              // 24-bit mantissa

struct PostOut {
    int      exp;
    uint32_t mant;
    bool     g, r, s;
};

int sext_e(uint32_t v) { return (v & (1u << (E_BITS - 1))) ? int(v | ~MASK_E) : int(v); }

// ---------------- reference model ----------------
PostOut model(uint32_t rem, uint32_t d, uint32_t q, int exp_base) {
    bool     neg    = rem & (1u << (W_BITS - 1));
    uint32_t corr   = neg ? ((rem + d) & MASK_W) : rem;
    bool     sticky = corr != 0;

    bool tiny = exp_base < 1;
    int  sh   = tiny ? 1 - exp_base : 0;

    PostOut o{};
    o.exp = tiny ? 1 : exp_base;
    if (sh >= Q_BITS) {
        o.mant = 0; o.g = false; o.r = false;
        o.s = (q != 0) || sticky;
    } else {
        uint64_t v = (uint64_t(q) << 26) >> sh;       // 52-bit {Q, 26'b0} >> sh
        o.mant = uint32_t(v >> 28) & MASK_M;
        o.g    = (v >> 27) & 1;
        o.r    = (v >> 26) & 1;
        o.s    = (v & ((1ull << 26) - 1)) != 0 || sticky;
    }
    return o;
}

class PostTest : public ::testing::Test {
protected:
    std::unique_ptr<Vdivsqrt_post> dut;
    void SetUp() override    { dut = std::make_unique<Vdivsqrt_post>(); }
    void TearDown() override { dut->final(); }

    PostOut run(uint32_t rem, uint32_t d, uint32_t q, int exp_base) {
        dut->partial_rem = rem & MASK_W;
        dut->divisor     = d & MASK_W;
        dut->quotient    = q & MASK_Q;
        dut->exp_base    = uint32_t(exp_base) & MASK_E;
        dut->eval();
        return {sext_e(dut->exp_result & MASK_E),
                dut->mant_result & MASK_M,
                bool(dut->g), bool(dut->r), bool(dut->s)};
    }

    void check(uint32_t rem, uint32_t d, uint32_t q, int exp_base) {
        PostOut got = run(rem, d, q, exp_base);
        PostOut ref = model(rem & MASK_W, d & MASK_W, q & MASK_Q, exp_base);
        std::ostringstream ctx;
        ctx << std::hex << "rem=0x" << rem << " d=0x" << d << " q=0x" << q
            << std::dec << " exp_base=" << exp_base;
        ASSERT_EQ(got.exp,  ref.exp)  << ctx.str();
        ASSERT_EQ(got.mant, ref.mant) << ctx.str();
        ASSERT_EQ(got.g,    ref.g)    << ctx.str();
        ASSERT_EQ(got.r,    ref.r)    << ctx.str();
        ASSERT_EQ(got.s,    ref.s)    << ctx.str();
    }
};

constexpr uint32_t D_1P25 = 0xA00000u << 2;          // 1.25 as {2'b00, m_b, 1'b0}
constexpr uint32_t Q_1P2  = 0x2666666;                // floor(1.2 * 2^25)
constexpr uint32_t Q_ONE  = 1u << 25;                 // 1.0

// walkthrough: 1.2, normal exponent, inexact
TEST_F(PostTest, WalkthroughNormal) {
    PostOut o = run(0x000100, D_1P25, Q_1P2, 127);
    EXPECT_EQ(o.exp, 127);
    EXPECT_EQ(o.mant, Q_1P2 >> 2);
    EXPECT_TRUE(o.g);
    EXPECT_FALSE(o.r);
    EXPECT_TRUE(o.s);
}

// exact result: remainder 0 -> no sticky
TEST_F(PostTest, ExactNoSticky) {
    PostOut o = run(0, D_1P25, Q_ONE, 127);
    EXPECT_EQ(o.mant, Q_ONE >> 2);
    EXPECT_FALSE(o.g); EXPECT_FALSE(o.r); EXPECT_FALSE(o.s);
}

// final w = -d corrects to 0 -> exact, no sticky
TEST_F(PostTest, NegRemainderCorrectsToZero) {
    uint32_t neg_d = (~D_1P25 + 1) & MASK_W;
    PostOut o = run(neg_d, D_1P25, Q_ONE, 127);
    EXPECT_FALSE(o.s);
}

// negative remainder that corrects to non-zero -> sticky
TEST_F(PostTest, NegRemainderSticky) {
    uint32_t neg_half_d = (~(D_1P25 >> 1) + 1) & MASK_W;
    PostOut o = run(neg_half_d, D_1P25, Q_ONE, 127);
    EXPECT_TRUE(o.s);
}

// exponent boundaries and subnormal shifts
TEST_F(PostTest, ExpBoundaries) {
    for (int e : {127, 2, 1, 0, -1, -2, -22, -23, -24, -25, -26, -40, -150})
        check(0, D_1P25, Q_1P2, e);
}

TEST_F(PostTest, TinyShiftByThree) {
    PostOut o = run(0, D_1P25, Q_ONE, -2);
    EXPECT_EQ(o.exp, 1);
    EXPECT_EQ(o.mant, (Q_ONE >> 2) >> 3);            // leading 1 moved down 3 places
    EXPECT_FALSE(o.s);
}

// shift >= 26: everything below r, s = 1 if anything was non-zero
TEST_F(PostTest, Clamp) {
    PostOut o = run(0, D_1P25, Q_ONE, -40);
    EXPECT_EQ(o.exp, 1);
    EXPECT_EQ(o.mant, 0u);
    EXPECT_FALSE(o.g); EXPECT_FALSE(o.r);
    EXPECT_TRUE(o.s);
}

TEST_F(PostTest, Random) {
    std::mt19937 rng(2026);
    std::uniform_int_distribution<uint32_t> q_frac(0, (1u << 25) - 1);
    std::uniform_int_distribution<uint32_t> m(0, 0x7FFFFF);
    std::uniform_int_distribution<uint32_t> rem_bits(0, MASK_W);
    std::uniform_int_distribution<int>      e(-160, 410);
    for (int i = 0; i < 50000; i++) {
        uint32_t d = ((0x800000 | m(rng)) << 2) & MASK_W;
        uint32_t q = (1u << 25) | q_frac(rng);        // quotient in [1, 2)
        uint32_t rem = (i % 4 == 0) ? 0 : rem_bits(rng);
        check(rem, d, q, e(rng));
    }
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    ::testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}