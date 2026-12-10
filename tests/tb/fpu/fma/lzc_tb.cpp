#include "Vfpu_lzc.h"
#include "gtest/gtest.h"
#include "verilated.h"
#include <random>

Vfpu_lzc* top;

// NOTE: ports assumed: result[75:0] -> lead_zero[6:0]

constexpr int SUM_WIDTH = 76;

typedef unsigned __int128 u128;
u128 bit(int n)  { return (u128)1 << n; }
u128 mask(int w) { return (w >= 128) ? ~(u128)0 : (((u128)1 << w) - 1); }

// software model
int model(u128 v) {
    v &= mask(SUM_WIDTH);
    for (int i = SUM_WIDTH - 1; i >= 0; i--)
        if ((v >> i) & 1) return SUM_WIDTH - 1 - i;
    return SUM_WIDTH;
}

class TestLzc:public ::testing::Test{
public:
    void set(u128 v){
        top->result[0] = (uint32_t)(v);             // 76 bits -> 3 x 32-bit words
        top->result[1] = (uint32_t)(v >> 32);
        top->result[2] = (uint32_t)(v >> 64) & 0xFFF;
        top->eval();
    }
    void check(int lz) {
        EXPECT_EQ(top->lead_zero, lz);
    }
};

// ---------------- edges ----------------
TEST_F(TestLzc, AllZero) {                          // no 1 anywhere -> 76
    set(0);
    check(76);
}

TEST_F(TestLzc, TopBitSet) {                        // bit 75 (adder carry) -> 0
    set(bit(75));
    check(0);
}

TEST_F(TestLzc, AllOnes) {
    set(mask(76));
    check(0);
}

TEST_F(TestLzc, BottomBitOnly) {                    // bit 0 -> 75
    set(1);
    check(75);
}

// ---------------- word boundaries (Verilator stores 32-bit words) ----------------
TEST_F(TestLzc, Bit74) { set(bit(74)); check(1);  }
TEST_F(TestLzc, Bit64) { set(bit(64)); check(11); }
TEST_F(TestLzc, Bit63) { set(bit(63)); check(12); }
TEST_F(TestLzc, Bit32) { set(bit(32)); check(43); }
TEST_F(TestLzc, Bit31) { set(bit(31)); check(44); }

// ---------------- only the first 1 counts ----------------
TEST_F(TestLzc, LowerBitsIgnored) {                 // first 1 at bit 47, junk below
    set(bit(47) | mask(40));
    check(28);
}

// ---------------- every single-bit position ----------------
TEST_F(TestLzc, EveryPosition) {
    for (int i = 0; i < SUM_WIDTH; i++) {
        set(bit(i));
        EXPECT_EQ(top->lead_zero, SUM_WIDTH - 1 - i) << "bit=" << i;
    }
}

// ---------------- random vs software model ----------------
TEST_F(TestLzc, RandomAgainstModel) {
    std::mt19937_64 rng(99);
    for (int i = 0; i < 20000; i++) {
        u128 v = (((u128)rng() << 64) | rng()) & mask(SUM_WIDTH);
        v >>= rng() % (SUM_WIDTH + 1);              // spread leading-zero counts
        set(v);
        ASSERT_EQ(top->lead_zero, model(v)) << "i=" << i;
    }
}

int main(int argc, char **argv) {
    top = new Vfpu_lzc;
    testing::InitGoogleTest(&argc, argv);
    int res = RUN_ALL_TESTS();
    top->final();
    delete top;
    return res;
}