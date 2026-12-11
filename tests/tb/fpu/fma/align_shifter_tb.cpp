#include "Vfma_align_shifter.h"
#include "gtest/gtest.h"
#include "verilated.h"
#include <random>

Vfma_align_shifter* top;

// NOTE: ports assumed: shamt[6:0], mant_c[23:0] -> c_al[74:0]

constexpr int WINDOW = 75;          // c_al width
constexpr int C_LSB  = 51;          // mant_c sits at [74:51] when shamt = 0

typedef unsigned __int128 u128;
u128 bit(int n)  { return (u128)1 << n; }
u128 mask(int w) { return (w >= 128) ? ~(u128)0 : (((u128)1 << w) - 1); }

// software model: place c at [74:51], shift right, OR everything shifted out into bit 0
u128 model(uint32_t mant_c, int shamt) {
    u128 v    = (u128)(mant_c & 0xFFFFFF) << C_LSB;
    u128 out  = v >> shamt;
    bool lost = (v & mask(shamt)) != 0;
    return out | (u128)lost;
}

class TestAlign:public ::testing::Test{
public:
    void set(uint32_t mant_c, int shamt){
        top->mant_c = mant_c;
        top->shamt  = shamt;
        top->eval();
    }
    // c_al is 75 bits -> 3 x 32-bit words
    u128 c_al() {
        return  (u128)top->c_al[0]
             | ((u128)top->c_al[1] << 32)
             | ((u128)(top->c_al[2] & 0x7FF) << 64);
    }
    void check(u128 expected) {
        EXPECT_TRUE(c_al() == expected)
            << "hi=" << std::hex << (uint64_t)(c_al() >> 64) << " lo=" << (uint64_t)c_al();
    }
};

// ---------------- no shift ----------------
TEST_F(TestAlign, ZeroShiftPlacesCAtTop) {          // hidden bit lands on bit 74
    set(0x800000, 0);
    check(bit(74));
}

TEST_F(TestAlign, ZeroShiftFullMantissa) {
    set(0xFFFFFF, 0);
    check(mask(24) << C_LSB);
}

TEST_F(TestAlign, ZeroCIsZero) {
    set(0, 40);
    check(0);
}

// ---------------- shifts that keep every bit ----------------
TEST_F(TestAlign, ShiftOne) {
    set(0x800001, 1);                               // lsb 51 -> 50
    check(bit(73) | bit(50));
}

TEST_F(TestAlign, ShiftToBottomExact) {             // lsb lands exactly on bit 0 (sticky slot)
    set(0x800001, 51);
    check(bit(23) | bit(0));
}

// ---------------- sticky ----------------
TEST_F(TestAlign, ShiftOutOneBitSetsSticky) {       // lsb falls off the bottom
    set(0x800001, 52);
    check(bit(22) | bit(0));
}

TEST_F(TestAlign, ShiftOutZerosNoSticky) {          // only zeros fall off -> bit 0 stays 0
    set(0x800000, 60);
    check(bit(14));
}

TEST_F(TestAlign, ShiftHiddenBitToZero) {           // hidden bit lands on bit 0 itself
    set(0x800000, 74);
    check(bit(0));
}

TEST_F(TestAlign, MaxShiftAllSticky) {              // shamt 75: everything shifted out
    set(0x800000, 75);
    check(bit(0));
}

TEST_F(TestAlign, MaxShiftFullMantissa) {
    set(0xFFFFFF, 75);
    check(bit(0));
}

// ---------------- random vs software model ----------------
TEST_F(TestAlign, RandomAgainstModel) {
    std::mt19937 rng(42);
    for (int i = 0; i < 20000; i++) {
        uint32_t m = rng() & 0xFFFFFF;
        if (i % 2) m |= 0x800000;                   // mostly normal c
        int sh = rng() % (WINDOW + 1);              // 0..75
        set(m, sh);
        u128 e = model(m, sh);
        ASSERT_TRUE(c_al() == e) << "mant_c=" << std::hex << m << std::dec << " shamt=" << sh;
    }
}

int main(int argc, char **argv) {
    top = new Vfma_align_shifter;
    testing::InitGoogleTest(&argc, argv);
    int res = RUN_ALL_TESTS();
    top->final();
    delete top;
    return res;
}