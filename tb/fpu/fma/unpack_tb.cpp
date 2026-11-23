#include "Vunpack.h"
#include "gtest/gtest.h"
#include "verilated.h"

Vunpack* top;

// shift the number of bits to match the class_bits value (a 5-bit bus)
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
    void check(uint32_t sign, uint32_t exp, uint32_t mant, uint32_t cls) {
        EXPECT_EQ(top->sign, sign);
        EXPECT_EQ(top->exp, exp);
        EXPECT_EQ(top->mant, mant);
        EXPECT_EQ(top->class_bits, cls);
    }
};

// positive and negative zeros
TEST_F(TestUnpack, PosZero) {
    set(0x00000000);
    check(0, 0x01, 0x000000, CLS_ZERO);
}

TEST_F(TestUnpack, NegZero) {
    set(0x80000000);
    check(1, 0x01, 0x000000, CLS_ZERO);
}

// normal numbers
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

// subnormals
TEST_F(TestUnpack, SmallestSubnormal) {
    set(0x00000001);
    check(0, 0x01, 0x000001, CLS_NONE);
}

TEST_F(TestUnpack, LargestSubnormal) {
    set(0x007FFFFF);
    check(0, 0x01, 0x7FFFFF, CLS_NONE);
}

TEST_F(TestUnpack, NegSubnormal) {
    set(0x80400000);
    check(1, 0x01, 0x400000, CLS_NONE);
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
    top = new Vunpack;
    testing::InitGoogleTest(&argc, argv);
    int res = RUN_ALL_TESTS();
    top->final();
    delete top;
    return res;
}