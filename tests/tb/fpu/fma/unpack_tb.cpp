#include "Vfpu_unpack.h"
#include "gtest/gtest.h"
#include "verilated.h"

Vfpu_unpack* top;

// shift the number of bits to match the class_bits value (the first 5 fields of fp_class_t)
constexpr uint8_t CLS_ZERO = 1u << 4;
constexpr uint8_t CLS_INF  = 1u << 3;
constexpr uint8_t CLS_NAN  = 1u << 2;
constexpr uint8_t CLS_QNAN = 1u << 1;
constexpr uint8_t CLS_SNAN = 1u << 0;
constexpr uint8_t CLS_NONE = 0;

class TestUnpack:public ::testing::Test{
public:
    void set(uint32_t val){
        top->val = val;
        top->eval();
    }
    // exp is now 10-bit signed: Verilator gives the raw bits, so sign-extend them
    int exp() {
        int v = top->exp & 0x3FF;
        return (v & 0x200) ? v - 0x400 : v;
    }
    void check(uint32_t sign, int exp_expected, uint32_t mant, uint32_t cls) {
        EXPECT_EQ(top->sign, sign);
        EXPECT_EQ(exp(), exp_expected);
        EXPECT_EQ(top->mant, mant);
        EXPECT_EQ(top->class_bits >> 2, cls);   // first 5 fields only: is_subnormal and is_normal (bits 1:0) were added later
    }
};

// positive and negative zeros
// mant is all 0 -> counts 24 leading zeros -> exp = 1 - 24 = -23 (harmless: zeros use special cases)
TEST_F(TestUnpack, PosZero) {
    set(0x00000000);
    check(0, -23, 0x000000, CLS_ZERO);
}

TEST_F(TestUnpack, NegZero) {
    set(0x80000000);
    check(1, -23, 0x000000, CLS_ZERO);
}

// normal numbers (no pre-normalisation: hidden bit already at bit 23)
TEST_F(TestUnpack, One) {
    set(0x3F800000);
    check(0, 0x7F, 0x800000, CLS_NONE);
}

TEST_F(TestUnpack, OnePointFive) {
    set(0x3FC00000);
    check(0, 0x7F, 0xC00000, CLS_NONE);
}

TEST_F(TestUnpack, NegTwo) {
    set(0xC0000000);
    check(1, 0x80, 0x800000, CLS_NONE);
}

TEST_F(TestUnpack, SmallestNormal) {
    set(0x00800000);
    check(0, 0x01, 0x800000, CLS_NONE);
}

TEST_F(TestUnpack, LargestFinite) {
    set(0x7F7FFFFF);
    check(0, 0xFE, 0xFFFFFF, CLS_NONE);
}

// subnormals: mantissa shifted left by k so bit 23 is 1, exp = 1 - k
TEST_F(TestUnpack, SmallestSubnormal) {     // k = 23
    set(0x00000001);
    check(0, -22, 0x800000, CLS_NONE);
}

TEST_F(TestUnpack, LargestSubnormal) {      // k = 1
    set(0x007FFFFF);
    check(0, 0, 0xFFFFFE, CLS_NONE);
}

TEST_F(TestUnpack, NegSubnormal) {          // k = 1
    set(0x80400000);
    check(1, 0, 0x800000, CLS_NONE);
}

TEST_F(TestUnpack, MidSubnormal) {          // 0x123: leading 1 at bit 8 -> k = 15
    set(0x00000123);
    check(0, -14, 0x918000, CLS_NONE);
}

// infinity
TEST_F(TestUnpack, PosInf) {
    set(0x7F800000);
    check(0, 0xFF, 0x800000, CLS_INF);
}

TEST_F(TestUnpack, NegInf) {
    set(0xFF800000);
    check(1, 0xFF, 0x800000, CLS_INF);
}

// qNaN
TEST_F(TestUnpack, CanonicalQNaN) {
    set(0x7FC00000);
    check(0, 0xFF, 0xC00000, CLS_NAN | CLS_QNAN);
}

TEST_F(TestUnpack, NegQNaNWithPayload) {
    set(0xFFC00001);
    check(1, 0xFF, 0xC00001, CLS_NAN | CLS_QNAN);
}

// sNaN
TEST_F(TestUnpack, SNaNSmallestPayload) {
    set(0x7F800001);
    check(0, 0xFF, 0x800001, CLS_NAN | CLS_SNAN);
}

TEST_F(TestUnpack, SNaNAllButBit22) {
    set(0x7FBFFFFF);
    check(0, 0xFF, 0xBFFFFF, CLS_NAN | CLS_SNAN);
}

int main(int argc, char **argv) {
    top = new Vfpu_unpack;
    testing::InitGoogleTest(&argc, argv);
    int res = RUN_ALL_TESTS();
    top->final();
    delete top;
    return res;
}