#include "Vfma_add_sub.h"
#include "gtest/gtest.h"
#include "verilated.h"
#include <random>

Vfma_add_sub* top;

// NOTE: ports assumed: eff_sub, sign_prod, prod[47:0], c_al[74:0]
//                      -> result[75:0], result_sign, result_zero

constexpr int SUM_WIDTH = 76;

typedef unsigned __int128 u128;
typedef __int128 s128;
u128 bit(int n)  { return (u128)1 << n; }
u128 mask(int w) { return (w >= 128) ? ~(u128)0 : (((u128)1 << w) - 1); }

// product value 1.0 in 2.46 format (units bit 46 of prod -> bit 47 of the window)
constexpr uint64_t PROD_ONE = 1ull << 46;
// c = 1.0 when it sits so its hidden bit is on window bit 47 (same place as prod units)
const u128 C_ONE = bit(47);

struct Out { u128 result; bool sign, zero; };

// software model
Out model(bool eff_sub, bool sign_prod, uint64_t prod, u128 c_al) {
    s128 p = (s128)((u128)(prod & mask(48)) << 1);  // {26'b0, prod, 1'b0}
    s128 c = (s128)(c_al & mask(75));
    s128 x = eff_sub ? p - c : p + c;
    bool c_larger = x < 0;
    u128 mag = (u128)(c_larger ? -x : x) & mask(SUM_WIDTH);
    return {mag, (bool)(sign_prod ^ c_larger), mag == 0};
}

class TestAddSub:public ::testing::Test{
public:
    void set(bool eff_sub, bool sign_prod, uint64_t prod, u128 c_al){
        top->eff_sub   = eff_sub;
        top->sign_prod = sign_prod;
        top->prod      = prod;                       // 48 bits fits a uint64
        top->c_al[0]   = (uint32_t)(c_al);           // 75 bits -> 3 words
        top->c_al[1]   = (uint32_t)(c_al >> 32);
        top->c_al[2]   = (uint32_t)(c_al >> 64) & 0x7FF;
        top->eval();
    }
    u128 result() {
        return  (u128)top->result[0]
             | ((u128)top->result[1] << 32)
             | ((u128)(top->result[2] & 0xFFF) << 64);
    }
    void check(u128 res, bool sign, bool zero) {
        EXPECT_TRUE(result() == res)
            << "hi=" << std::hex << (uint64_t)(result() >> 64) << " lo=" << (uint64_t)result();
        EXPECT_EQ(top->result_sign, sign);
        EXPECT_EQ(top->result_zero, zero);
    }
};

// ---------------- addition ----------------
TEST_F(TestAddSub, OnePlusOne) {                    // 1 + 1 = 2 -> bit 48
    set(0, 0, PROD_ONE, C_ONE);
    check(bit(48), 0, 0);
}

TEST_F(TestAddSub, AddKeepsProductSign) {           // -(1) + -(1): magnitude add, sign stays
    set(0, 1, PROD_ONE, C_ONE);
    check(bit(48), 1, 0);
}

TEST_F(TestAddSub, ZeroProductPassesC) {            // c alone comes straight through
    set(0, 0, 0, mask(75));
    check(mask(75), 0, 0);
}

TEST_F(TestAddSub, CarryOutOfC) {                   // c all ones + product 1 at bit 1
    set(0, 0, 1, mask(75) & ~(u128)1);              // c = ...110, prod_al = 2
    check(bit(75), 0, 0);
}

TEST_F(TestAddSub, ZeroPlusZero) {
    set(0, 0, 0, 0);
    check(0, 0, 1);
}

// ---------------- subtraction, product larger ----------------
TEST_F(TestAddSub, TwoMinusOne) {                   // prod 2.0 - c 1.0 = 1.0
    set(1, 0, PROD_ONE << 1, C_ONE);
    check(bit(47), 0, 0);
}

TEST_F(TestAddSub, ProductLargerKeepsSign) {
    set(1, 1, PROD_ONE << 1, C_ONE);
    check(bit(47), 1, 0);
}

// ---------------- subtraction, c larger ----------------
TEST_F(TestAddSub, OneMinusTwo) {                   // prod 1.0 - c 2.0 -> |-1| , sign flips
    set(1, 0, PROD_ONE, C_ONE << 1);
    check(bit(47), 1, 0);
}

TEST_F(TestAddSub, CLargerNegativeProduct) {        // sign_prod 1, c larger -> result positive
    set(1, 1, PROD_ONE, C_ONE << 1);
    check(bit(47), 0, 0);
}

TEST_F(TestAddSub, CMuchLarger) {                   // c at the top of the window, tiny product
    set(1, 0, 1, bit(74));
    check(bit(74) - 2, 1, 0);
}

// ---------------- exact cancellation ----------------
TEST_F(TestAddSub, ExactCancel) {
    set(1, 0, PROD_ONE, C_ONE);
    check(0, 0, 1);
}

TEST_F(TestAddSub, ExactCancelNegative) {
    set(1, 1, PROD_ONE, C_ONE);
    check(0, 1, 1);
}

// ---------------- sticky slot (bit 0) ----------------
TEST_F(TestAddSub, StickyBitAdds) {                 // c sticky bit 0 just passes through
    set(0, 0, PROD_ONE, C_ONE | 1);
    check(bit(48) | 1, 0, 0);
}

TEST_F(TestAddSub, StickyBitSubtracts) {            // 1.0 - (1.0 + sticky) -> tiny, c larger
    set(1, 0, PROD_ONE, C_ONE | 1);
    check(1, 1, 0);
}

// ---------------- random vs software model ----------------
TEST_F(TestAddSub, RandomAgainstModel) {
    std::mt19937_64 rng(7);
    for (int i = 0; i < 20000; i++) {
        bool es = rng() & 1, sp = rng() & 1;
        uint64_t p = rng() & mask(48);
        u128 c = (((u128)rng() << 64) | rng()) & mask(75);
        if (i % 4 == 1) c >>= rng() % 75;           // vary c's size
        if (i % 4 == 2) c = (u128)p << 1 ^ (rng() & 0xFF); // near-cancellation
        if (i % 4 == 3) p >>= rng() % 48;

        set(es, sp, p, c);
        Out m = model(es, sp, p, c);
        ASSERT_TRUE(result() == m.result) << "i=" << i;
        ASSERT_EQ(top->result_sign, m.sign) << "i=" << i;
        ASSERT_EQ(top->result_zero, m.zero) << "i=" << i;
    }
}

int main(int argc, char **argv) {
    top = new Vfma_add_sub;
    testing::InitGoogleTest(&argc, argv);
    int res = RUN_ALL_TESTS();
    top->final();
    delete top;
    return res;
}