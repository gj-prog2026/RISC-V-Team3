#include "Vfpu_rounder.h"
#include "gtest/gtest.h"
#include "verilated.h"

Vfpu_rounder* top;

// rnd_mode encodings (match rnd_mode_e in fpu_pkg.sv)
constexpr uint8_t RNE = 0b000;
constexpr uint8_t RTZ = 0b001;
constexpr uint8_t RDN = 0b010;
constexpr uint8_t RUP = 0b011;
constexpr uint8_t RMM = 0b100;

// flags = {OF, UF, NX}
constexpr uint8_t F_OF   = 1u << 2;
constexpr uint8_t F_UF   = 1u << 1;
constexpr uint8_t F_NX   = 1u << 0;
constexpr uint8_t F_NONE = 0;

// helper values

// +1.0 in floating point form
constexpr uint32_t ONE        = 0x3F800000;
constexpr uint32_t POS_INF    = 0x7F800000;
constexpr uint32_t NEG_INF    = 0xFF800000;
// largest finite value
constexpr uint32_t POS_MAX    = 0x7F7FFFFF;
// same as POS_MAX but with MSB = 1
constexpr uint32_t NEG_MAX    = 0xFF7FFFFF;

class TestRounder:public ::testing::Test{
public:
    // exp is the internal (biased, signed 10-bit) exponent from shift_exp
    void set(int exp, uint8_t mode, bool sign, bool zero,
             uint32_t mant, bool g, bool r, bool s){
        // 10-bit two's complement
        top->exp_result  = exp & 0x3FF;   
        top->rnd_mode    = mode;
        top->result_sign = sign;
        top->result_zero = zero;
        // 24 bits (include hidden bit)
        top->mant_result = mant;          
        top->g = g;
        top->r = r;
        top->s = s;
        top->eval();
    }
    void check(uint32_t result, uint32_t flags) {
        EXPECT_EQ(top->result, result);
        EXPECT_EQ(top->flags, flags);
    }
};

//exact value
TEST_F(TestRounder, ExactOne) {
    set(127, RNE, 0, 0, 0x800000, 0, 0, 0);
    check(ONE, F_NONE);
}

//RNE

// lsb 0, exactly half -> keep
TEST_F(TestRounder, RNE_TieEvenKeeps) { 
    set(127, RNE, 0, 0, 0x800000, 1, 0, 0);
    check(0x3F800000, F_NX);
}

// lsb 1, exactly half -> +1 (to even) (since up_bound 0x800010)
TEST_F(TestRounder, RNE_TieOddRoundsUp) {        
    set(127, RNE, 0, 0, 0x800001, 1, 0, 0);
    check(0x3F800002, F_NX);
}

// g = 1 and r = 0; s = 1
TEST_F(TestRounder, RNE_MoreThanHalf) {
    set(127, RNE, 0, 0, 0x800000, 1, 0, 1);
    check(0x3F800001, F_NX);
}

// g = 0 but r = 1; s = 1
TEST_F(TestRounder, RNE_LessThanHalf) {
    set(127, RNE, 0, 0, 0x800000, 0, 1, 1);
    check(0x3F800000, F_NX);
}
// magnitude rounds up, sign kept
TEST_F(TestRounder, RNE_NegativeMoreThanHalf) {  
    set(127, RNE, 1, 0, 0x800000, 1, 1, 0);
    check(0xBF800001, F_NX);
}

//RTZ
TEST_F(TestRounder, RTZ_MoreThanHalfTruncates) {
    set(127, RTZ, 0, 0, 0x800000, 1, 1, 1);
    check(0x3F800000, F_NX);
}

TEST_F(TestRounder, RTZ_NegativeTruncates) {
    set(127, RTZ, 1, 0, 0x800000, 1, 1, 1);
    check(0xBF800000, F_NX);
}

//RDN
TEST_F(TestRounder, RDN_PositiveKeeps) {
    set(127, RDN, 0, 0, 0x800000, 1, 1, 1);
    check(0x3F800000, F_NX);
}

// tiny dropped part still rounds
TEST_F(TestRounder, RDN_NegativeRoundsAway) {
    set(127, RDN, 1, 0, 0x800000, 0, 0, 1);
    check(0xBF800001, F_NX);
}

//RUP
TEST_F(TestRounder, RUP_PositiveRoundsUp) {
    set(127, RUP, 0, 0, 0x800000, 0, 0, 1);
    check(0x3F800001, F_NX);
}

TEST_F(TestRounder, RUP_NegativeKeeps) {
    set(127, RUP, 1, 0, 0x800000, 1, 1, 1);
    check(0xBF800000, F_NX);
}

// RMM
// same input as RNE_TieEvenKeeps, different answer
TEST_F(TestRounder, RMM_TieRoundsAway) {         
    set(127, RMM, 0, 0, 0x800000, 1, 0, 0);
    check(0x3F800001, F_NX);
}

TEST_F(TestRounder, RMM_LessThanHalfKeeps) {
    set(127, RMM, 0, 0, 0x800000, 0, 1, 1);
    check(0x3F800000, F_NX);
}

// mantissa carry
// e.g (in none floating point case) 1.111...1 rounds up to 2.0
TEST_F(TestRounder, CarryToNextPower) {          
    set(127, RNE, 0, 0, 0xFFFFFF, 1, 1, 0);
    check(0x40000000, F_NX);
}

TEST_F(TestRounder, LargestFiniteExactStays) {
    set(254, RNE, 0, 0, 0xFFFFFF, 0, 0, 0);
    check(POS_MAX, F_NONE);
}

//overflow
// max finite rounds up past 254 -> inf
TEST_F(TestRounder, RNE_OverflowByCarry) {       
    set(254, RNE, 0, 0, 0xFFFFFF, 1, 1, 0);
    check(POS_INF, F_OF | F_NX);
}

TEST_F(TestRounder, RNE_OverflowNegative) {
    set(255, RNE, 1, 0, 0x800000, 0, 0, 0);
    check(NEG_INF, F_OF | F_NX);
}

TEST_F(TestRounder, RTZ_OverflowGivesMax) {
    set(255, RTZ, 0, 0, 0x800000, 0, 0, 0);
    check(POS_MAX, F_OF | F_NX);
}

TEST_F(TestRounder, RTZ_OverflowNegativeGivesMax) {
    set(255, RTZ, 1, 0, 0x800000, 0, 0, 0);
    check(NEG_MAX, F_OF | F_NX);
}

TEST_F(TestRounder, RDN_OverflowPositiveGivesMax) {
    set(255, RDN, 0, 0, 0x800000, 0, 0, 0);
    check(POS_MAX, F_OF | F_NX);
}

TEST_F(TestRounder, RDN_OverflowNegativeGivesInf) {
    set(255, RDN, 1, 0, 0x800000, 0, 0, 0);
    check(NEG_INF, F_OF | F_NX);
}

TEST_F(TestRounder, RUP_OverflowPositiveGivesInf) {
    set(255, RUP, 0, 0, 0x800000, 0, 0, 0);
    check(POS_INF, F_OF | F_NX);
}

TEST_F(TestRounder, RUP_OverflowNegativeGivesMax) {
    set(255, RUP, 1, 0, 0x800000, 0, 0, 0);
    check(NEG_MAX, F_OF | F_NX);
}

TEST_F(TestRounder, RMM_OverflowGivesInf) {
    set(300, RMM, 0, 0, 0x800000, 0, 0, 0);
    check(POS_INF, F_OF | F_NX);
}

// exact cancellation (result_zero)
// should have -0 (specified in IEEE754)
TEST_F(TestRounder, ZeroRNEIsPositive) {
    set(1, RNE, 0, 1, 0x000000, 0, 0, 0);
    check(0x00000000, F_NONE);
}

TEST_F(TestRounder, ZeroRDNIsNegative) {
    set(1, RDN, 0, 1, 0x000000, 0, 0, 0);
    check(0x80000000, F_NONE);
}

// --------- subnormals ----------- //
// it's subnomrals when hidden bit 0 so exponent field 0, no flags
TEST_F(TestRounder, SubnormalExact) {            
    set(1, RNE, 0, 0, 0x400000, 0, 0, 0);
    check(0x00400000, F_NONE);
}

// tiny and inexact: sets UF to 1
TEST_F(TestRounder, SubnormalInexactUnderflows) { 
    set(1, RNE, 0, 0, 0x400000, 0, 1, 0);
    check(0x00400000, F_UF | F_NX);
}

// carries into hidden bit -> normal, no UF
TEST_F(TestRounder, SubnormalRoundsToSmallestNormal) { 
    set(1, RNE, 0, 0, 0x7FFFFF, 1, 1, 0);
    check(0x00800000, F_NX);
}

// magnitude rounds up in RDN
TEST_F(TestRounder, NegativeSubnormalRDN) {
    set(1, RDN, 1, 0, 0x000001, 0, 0, 1);
    check(0x80000002, F_UF | F_NX);
}

TEST_F(TestRounder, TinyAfterRoundingStillUF) {   // carries to smallest normal, but tiny at 24-bit precision
    set(1, RUP, 0, 0, 0x7FFFFF, 0, 0, 1);
    check(0x00800000, F_UF | F_NX);
}

TEST_F(TestRounder, CarryToNormalNotTiny) {       // would carry even with 24 bits -> no UF
    set(1, RNE, 0, 0, 0x7FFFFF, 1, 1, 0);
    check(0x00800000, F_NX);
}

int main(int argc, char **argv) {
    top = new Vfpu_rounder;
    testing::InitGoogleTest(&argc, argv);
    int res = RUN_ALL_TESTS();
    top->final();
    delete top;
    return res;
}