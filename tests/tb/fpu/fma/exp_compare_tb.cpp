#include "Vfma_exp_compare.h"
#include "gtest/gtest.h"
#include "verilated.h"
#include <random>

Vfma_exp_compare* top;


// exp inputs are the unpacked exponents (subnormal already turned into 1)

constexpr int BIAS      = 127;
constexpr int HEAD      = 27;   // c's MSB at window bit 74, product units bit at 47
constexpr int MAX_SHIFT = 75;

struct Out { int shamt; int exp_base; };

// software model
Out model(int ea, int eb, int ec, bool zero_c) {
    int exp_prod = ea + eb - BIAS;
    int d = exp_prod - ec + HEAD;
    if (d <= 0)         return {0, zero_c ? exp_prod + HEAD : ec};
    if (d < MAX_SHIFT)  return {d, exp_prod + HEAD};
    return {MAX_SHIFT, exp_prod + HEAD};
}

class TestExpCompare:public ::testing::Test{
public:
    void set(int ea, int eb, int ec, bool zero_c){
        top->ea     = ea;
        top->eb     = eb;
        top->ec     = ec;
        top->is_zero_c = zero_c;
        top->eval();
    }
    // 10-bit two's complement -> int
    int exp_base() {
        int v = top->exp_base & 0x3FF;
        return (v & 0x200) ? v - 0x400 : v;
    }
    void check(int shamt, int exp_base_expected) {
        EXPECT_EQ(top->shamt, shamt);
        EXPECT_EQ(exp_base(), exp_base_expected);
    }
};

// ---------------- c and product the same size ----------------
TEST_F(TestExpCompare, EqualExponents) {            // 1*1 + 1: d = 27 (just the head start)
    set(127, 127, 127, 0);
    check(27, 154);
}

// ---------------- c smaller than product (normal right shift) ----------------
TEST_F(TestExpCompare, CSmallerByTen) {             // d = 37
    set(127, 127, 117, 0);
    check(37, 154);
}

TEST_F(TestExpCompare, LastRealShift) {             // d = 74: c's hidden bit lands on bit 0
    set(127, 127, 80, 0);
    check(74, 154);
}

TEST_F(TestExpCompare, ClampAtMaxShift) {           // d = 75: c is all sticky
    set(127, 127, 79, 0);
    check(75, 154);
}

TEST_F(TestExpCompare, ClampFarAway) {              // d = 407: still clamped to 75
    set(254, 254, 1, 0);
    check(75, 408);
}

// ---------------- c larger than product ----------------
TEST_F(TestExpCompare, OneShiftLeft) {              // d = 1
    set(127, 127, 153, 0);
    check(1, 154);
}

TEST_F(TestExpCompare, DExactlyZero) {              // c exactly fills the head start
    set(127, 127, 154, 0);
    check(0, 154);
}

TEST_F(TestExpCompare, CMuchBigger) {               // 1*1 + 2^30: d = -3 -> c at top, base = ec
    set(127, 127, 157, 0);
    check(0, 157);
}

TEST_F(TestExpCompare, CHugeProductTiny) {          // d = -352: very negative, must NOT clamp
    set(1, 1, 254, 0);
    check(0, 254);
}

// ---------------- c is zero ----------------
TEST_F(TestExpCompare, ZeroCUsesProductExponent) {  // d <= 0 but c is 0 -> base from product
    set(1, 1, 1, 1);                                // exp_prod = -125, d = -97
    check(0, -98);
}

TEST_F(TestExpCompare, ZeroCWithPositiveD) {        // zero flag only matters when d <= 0
    set(127, 127, 1, 1);
    check(75, 154);
}

// ---------------- tiny product (exp_prod negative) ----------------
TEST_F(TestExpCompare, NegativeExpProd) {           // exp_prod = -100, d = -100 - 1 + 27 = -74
    set(14, 13, 1, 0);
    check(0, 1);
}

TEST_F(TestExpCompare, NegativeExpProdStillShifts) { // exp_prod = -20, d = -20 - 1 + 27 = 6
    set(54, 53, 1, 0);
    check(6, 7);
}

// ---------------- sweep every ec for fixed product ----------------
TEST_F(TestExpCompare, SweepEc) {
    for (int ec = 1; ec <= 254; ec++) {
        for (int zc = 0; zc <= 1; zc++) {
            set(127, 127, ec, zc);
            Out m = model(127, 127, ec, zc);
            EXPECT_EQ(top->shamt, m.shamt)   << "ec=" << ec << " zero_c=" << zc;
            EXPECT_EQ(exp_base(), m.exp_base) << "ec=" << ec << " zero_c=" << zc;
        }
    }
}

// ---------------- random vs software model ----------------
TEST_F(TestExpCompare, RandomAgainstModel) {
    std::mt19937 rng(2026);
    for (int i = 0; i < 20000; i++) {
        int ea = rng() % 254 + 1, eb = rng() % 254 + 1, ec = rng() % 254 + 1;
        bool zc = (rng() % 8) == 0;
        set(ea, eb, ec, zc);
        Out m = model(ea, eb, ec, zc);
        ASSERT_EQ(top->shamt, m.shamt)    << "ea=" << ea << " eb=" << eb << " ec=" << ec << " zc=" << zc;
        ASSERT_EQ(exp_base(), m.exp_base) << "ea=" << ea << " eb=" << eb << " ec=" << ec << " zc=" << zc;
    }
}

int main(int argc, char **argv) {
    top = new Vfma_exp_compare;
    testing::InitGoogleTest(&argc, argv);
    int res = RUN_ALL_TESTS();
    top->final();
    delete top;
    return res;
}