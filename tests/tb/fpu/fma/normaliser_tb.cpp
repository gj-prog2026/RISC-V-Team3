#include "Vfma_normaliser.h"
#include "gtest/gtest.h"
#include "verilated.h"
#include <random>

Vfma_normaliser* top;

// sizes (match fpu_pkg.sv / normaliser.sv)
constexpr int SUM_WIDTH = 76;   // adder output
constexpr int CATCH     = 25;   // catch zone below result
constexpr int VEC       = SUM_WIDTH + CATCH;   // 101
constexpr int CLAMP     = 26;   // right shifts >= this are clamped

typedef unsigned __int128 u128;

// build a 76-bit result from a high part (bits 75..64) and a low part (bits 63..0)
u128 make(uint64_t hi, uint64_t lo) {
    return ((u128)(hi & 0xFFF) << 64) | lo;
}

// a single 1 at bit position n of result
u128 bit(int n) { return (u128)1 << n; }

u128 mask(int w) { return (w >= 128) ? ~(u128)0 : (((u128)1 << w) - 1); }

struct Out { uint32_t mant; bool g, r, s; };

// software model of the normaliser
Out model(u128 result, int shift) {
    result &= mask(SUM_WIDTH);
    if (shift <= -CLAMP) return {0, 0, 0, result != 0};
    u128 v = result << CATCH;                       // {result, 25'b0}
    if (shift < 0) v >>= -shift;
    else           v = (v << shift) & mask(VEC);    // bits shifted off the top are lost
    Out o;
    o.mant = (uint32_t)((v >> (VEC - 24)) & 0xFFFFFF);
    o.g    = (v >> (VEC - 25)) & 1;
    o.r    = (v >> (VEC - 26)) & 1;
    o.s    = (v & mask(VEC - 26)) != 0;
    return o;
}

class TestNormaliser:public ::testing::Test{
public:
    // shift > 0: left, shift < 0: right
    void set(u128 result, int shift){
        top->allowed_shift = shift & 0x3FF;         // 10-bit two's complement
        top->result[0] = (uint32_t)(result);        // 76 bits -> 3 x 32-bit words
        top->result[1] = (uint32_t)(result >> 32);
        top->result[2] = (uint32_t)(result >> 64) & 0xFFF;
        top->eval();
    }
    void check(uint32_t mant, bool g, bool r, bool s) {
        EXPECT_EQ(top->mant_result, mant);
        EXPECT_EQ(top->g, g);
        EXPECT_EQ(top->r, r);
        EXPECT_EQ(top->s, s);
    }
};

// ---------------- no shift ----------------
TEST_F(TestNormaliser, ZeroResult) {
    set(0, 0);
    check(0, 0, 0, 0);
}

TEST_F(TestNormaliser, CarryBitAlreadyAtTop) {      // leading 1 at bit 75, shift 0
    set(bit(75), 0);
    check(0x800000, 0, 0, 0);
}

TEST_F(TestNormaliser, GuardRoundStickyPositions) { // result[51] -> g, [50] -> r, [0] -> s
    set(bit(75) | bit(51) | bit(50) | bit(0), 0);
    check(0x800000, 1, 1, 1);
}

TEST_F(TestNormaliser, MantissaLsb) {               // result[52] is the mantissa lsb
    set(bit(75) | bit(52), 0);
    check(0x800001, 0, 0, 0);
}

// ---------------- left shifts ----------------
TEST_F(TestNormaliser, LeftShiftOne) {              // leading 1 at bit 74 (no carry)
    set(bit(74) | bit(50), 1);                      // bit 50 moves to 51 -> g
    check(0x800000, 1, 0, 0);
}

TEST_F(TestNormaliser, LeftShiftBringsStickyBitsUp) { // bit 25 shifted by 26 -> bit 51 -> g
    set(bit(49) | bit(25), 26);
    check(0x800000, 1, 0, 0);
}

TEST_F(TestNormaliser, LeftShiftMax) {              // only bit 0 set, shift 75
    set(bit(0), 75);
    check(0x800000, 0, 0, 0);
}

TEST_F(TestNormaliser, HeavyCancellationPattern) {  // 1.0101... sitting low in the window
    set(bit(30) | bit(28) | bit(26), 45);           // 30 -> 75
    check(0xA80000, 0, 0, 0);
}

// ---------------- right shifts (tiny results) ----------------
TEST_F(TestNormaliser, RightShiftOne) {             // hidden bit drops to 0
    set(bit(75) | bit(52), -1);                     // bit 52 -> 51 (g)
    check(0x400000, 1, 0, 0);
}

TEST_F(TestNormaliser, RightShiftIntoCatchZone) {   // bit 0 lands in the catch zone -> sticky
    set(bit(75) | bit(0), -3);
    check(0x100000, 0, 0, 1);
}

TEST_F(TestNormaliser, RightShiftMaxNoClamp) {      // shift 25: top bit of result lands in r
    set(bit(75), -25);
    check(0, 0, 1, 0);
}

TEST_F(TestNormaliser, RightShift24GoesToG) {
    set(bit(75), -24);
    check(0, 1, 0, 0);
}

TEST_F(TestNormaliser, RightShift23GoesToMantLsb) {
    set(bit(75), -23);
    check(1, 0, 0, 0);
}

// ---------------- clamp ----------------
TEST_F(TestNormaliser, ClampAtExactlyClamp) {       // shift 26: everything sticky
    set(bit(75) | bit(3), -CLAMP);
    check(0, 0, 0, 1);
}

TEST_F(TestNormaliser, ClampZeroStaysZero) {
    set(0, -CLAMP);
    check(0, 0, 0, 0);
}

TEST_F(TestNormaliser, ClampFarRight) {             // very negative shift
    set(bit(0), -200);
    check(0, 0, 0, 1);
}

// ---------------- random vs software model ----------------
TEST_F(TestNormaliser, RandomAgainstModel) {
    std::mt19937_64 rng(1234);
    for (int i = 0; i < 20000; i++) {
        u128 res = make(rng(), rng());
        // sometimes make sparse / low results so left shifts are meaningful
        if (i % 3 == 1) res &= mask(rng() % SUM_WIDTH + 1);
        if (i % 3 == 2) res = bit(rng() % SUM_WIDTH) | (res & mask(rng() % 40));
        int shift = (int)(rng() % 140) - 60;        // -60 .. 79
        if (shift > 75) shift = 75;

        set(res, shift);
        Out m = model(res, shift);
        ASSERT_EQ(top->mant_result, m.mant) << "shift=" << shift << " i=" << i;
        ASSERT_EQ(top->g, m.g) << "shift=" << shift << " i=" << i;
        ASSERT_EQ(top->r, m.r) << "shift=" << shift << " i=" << i;
        ASSERT_EQ(top->s, m.s) << "shift=" << shift << " i=" << i;
    }
}

int main(int argc, char **argv) {
    top = new Vfma_normaliser;
    testing::InitGoogleTest(&argc, argv);
    int res = RUN_ALL_TESTS();
    top->final();
    delete top;
    return res;
}