// divsqrt_special_case_tb.cpp
#include <gtest/gtest.h>
#include <memory>
#include "Vdivsqrt_special_case.h"
#include "verilated.h"

// fp_class_t = {is_zero, is_inf, is_nan, is_qnan, is_snan, is_subnormal, is_normal}, first field = MSB
constexpr uint8_t CLS_NORMAL = 0x01;
constexpr uint8_t CLS_ZERO   = 0x40;
constexpr uint8_t CLS_INF    = 0x20;
constexpr uint8_t CLS_QNAN   = 0x10 | 0x08;   // is_nan | is_qnan
constexpr uint8_t CLS_SNAN   = 0x10 | 0x04;   // is_nan | is_snan

constexpr uint32_t F_POS_ZERO  = 0x00000000;
constexpr uint32_t F_NEG_ZERO  = 0x80000000;
constexpr uint32_t F_POS_INF   = 0x7F800000;
constexpr uint32_t F_NEG_INF   = 0xFF800000;
constexpr uint32_t F_CANON_NAN = 0x7FC00000;

struct Out {
    bool     is_special;
    bool     nv;
    bool     dz;
    uint32_t result;
};

class SpecialCaseTest : public ::testing::Test {
protected:
    std::unique_ptr<Vdivsqrt_special_case> dut;

    void SetUp() override    { dut = std::make_unique<Vdivsqrt_special_case>(); }
    void TearDown() override { dut->final(); }

    Out run(uint8_t cls_a, uint8_t cls_b, bool is_sqrt, bool result_sign, bool sa) {
        dut->class_bits_a = cls_a;
        dut->class_bits_b = cls_b;
        dut->is_sqrt      = is_sqrt;
        dut->result_sign  = result_sign;
        dut->sa           = sa;
        dut->eval();
        return {static_cast<bool>(dut->is_special),
                static_cast<bool>(dut->nv),
                static_cast<bool>(dut->dz),
                dut->special_result};
    }

    // div: result_sign = sa ^ sb (from sign_logic); sa unused here
    Out div(uint8_t a, uint8_t b, bool result_sign) { return run(a, b, false, result_sign, false); }
    // sqrt: b is junk, result_sign is 0 from sign_logic
    Out sqrt(uint8_t a, bool sa, uint8_t junk_b = CLS_NORMAL) { return run(a, junk_b, true, false, sa); }

    void expect_special(const Out& o, uint32_t result, bool nv, bool dz) {
        EXPECT_TRUE(o.is_special);
        EXPECT_EQ(o.result, result);
        EXPECT_EQ(o.nv, nv);
        EXPECT_EQ(o.dz, dz);
    }
    void expect_not_special(const Out& o) {
        EXPECT_FALSE(o.is_special);
        EXPECT_FALSE(o.nv);
        EXPECT_FALSE(o.dz);
    }
};

// ---------------------------- sqrt ----------------------------

TEST_F(SpecialCaseTest, SqrtPositiveNormalNotSpecial) { expect_not_special(sqrt(CLS_NORMAL, false)); }
TEST_F(SpecialCaseTest, SqrtNegativeNormalInvalid)    { expect_special(sqrt(CLS_NORMAL, true), F_CANON_NAN, true,  false); }
TEST_F(SpecialCaseTest, SqrtPosZero)                  { expect_special(sqrt(CLS_ZERO,   false), F_POS_ZERO, false, false); }
TEST_F(SpecialCaseTest, SqrtNegZeroGivesNegZero)      { expect_special(sqrt(CLS_ZERO,   true),  F_NEG_ZERO, false, false); }
TEST_F(SpecialCaseTest, SqrtPosInf)                   { expect_special(sqrt(CLS_INF,    false), F_POS_INF,  false, false); }
TEST_F(SpecialCaseTest, SqrtNegInfInvalid)            { expect_special(sqrt(CLS_INF,    true),  F_CANON_NAN, true, false); }
TEST_F(SpecialCaseTest, SqrtQnanNoNv)                 { expect_special(sqrt(CLS_QNAN,   false), F_CANON_NAN, false, false); }
TEST_F(SpecialCaseTest, SqrtNegQnanNoNv)              { expect_special(sqrt(CLS_QNAN,   true),  F_CANON_NAN, false, false); }
TEST_F(SpecialCaseTest, SqrtSnanRaisesNv)             { expect_special(sqrt(CLS_SNAN,   false), F_CANON_NAN, true,  false); }

// junk operand b must be ignored for sqrt
TEST_F(SpecialCaseTest, SqrtIgnoresJunkB) {
    expect_not_special(sqrt(CLS_NORMAL, false, CLS_SNAN));
    expect_not_special(sqrt(CLS_NORMAL, false, CLS_ZERO));
    expect_not_special(sqrt(CLS_NORMAL, false, CLS_INF));
}

// ---------------------------- div -----------------------------

TEST_F(SpecialCaseTest, DivNormalNotSpecial)      { expect_not_special(div(CLS_NORMAL, CLS_NORMAL, false)); }

TEST_F(SpecialCaseTest, DivFiniteByZeroPos)       { expect_special(div(CLS_NORMAL, CLS_ZERO, false), F_POS_INF, false, true); }
TEST_F(SpecialCaseTest, DivFiniteByZeroNeg)       { expect_special(div(CLS_NORMAL, CLS_ZERO, true),  F_NEG_INF, false, true); }
TEST_F(SpecialCaseTest, DivInfByZeroNoDz)         { expect_special(div(CLS_INF,    CLS_ZERO, false), F_POS_INF, false, false); }

TEST_F(SpecialCaseTest, DivZeroByZeroInvalid)     { expect_special(div(CLS_ZERO, CLS_ZERO, false), F_CANON_NAN, true, false); }
TEST_F(SpecialCaseTest, DivInfByInfInvalid)       { expect_special(div(CLS_INF,  CLS_INF,  true),  F_CANON_NAN, true, false); }

TEST_F(SpecialCaseTest, DivFiniteByInfPos)        { expect_special(div(CLS_NORMAL, CLS_INF, false), F_POS_ZERO, false, false); }
TEST_F(SpecialCaseTest, DivFiniteByInfNeg)        { expect_special(div(CLS_NORMAL, CLS_INF, true),  F_NEG_ZERO, false, false); }
TEST_F(SpecialCaseTest, DivZeroByInf)             { expect_special(div(CLS_ZERO,   CLS_INF, false), F_POS_ZERO, false, false); }

TEST_F(SpecialCaseTest, DivZeroByFinitePos)       { expect_special(div(CLS_ZERO, CLS_NORMAL, false), F_POS_ZERO, false, false); }
TEST_F(SpecialCaseTest, DivZeroByFiniteNeg)       { expect_special(div(CLS_ZERO, CLS_NORMAL, true),  F_NEG_ZERO, false, false); }

TEST_F(SpecialCaseTest, DivInfByFinitePos)        { expect_special(div(CLS_INF, CLS_NORMAL, false), F_POS_INF, false, false); }
TEST_F(SpecialCaseTest, DivInfByFiniteNeg)        { expect_special(div(CLS_INF, CLS_NORMAL, true),  F_NEG_INF, false, false); }

// NaN priority: any sNaN raises NV, even if the other input is a qNaN
TEST_F(SpecialCaseTest, DivQnanOnlyNoNv) {
    expect_special(div(CLS_QNAN,   CLS_NORMAL, false), F_CANON_NAN, false, false);
    expect_special(div(CLS_NORMAL, CLS_QNAN,   false), F_CANON_NAN, false, false);
}
TEST_F(SpecialCaseTest, DivSnanRaisesNv) {
    expect_special(div(CLS_SNAN,   CLS_NORMAL, false), F_CANON_NAN, true, false);
    expect_special(div(CLS_NORMAL, CLS_SNAN,   false), F_CANON_NAN, true, false);
}
TEST_F(SpecialCaseTest, DivQnanAndSnanRaisesNv) {
    expect_special(div(CLS_QNAN, CLS_SNAN, false), F_CANON_NAN, true, false);
    expect_special(div(CLS_SNAN, CLS_QNAN, false), F_CANON_NAN, true, false);
}
// NaN beats the zero / inf rules
TEST_F(SpecialCaseTest, DivNanBeatsZeroAndInf) {
    expect_special(div(CLS_QNAN, CLS_ZERO, false), F_CANON_NAN, false, false);   // no DZ
    expect_special(div(CLS_ZERO, CLS_QNAN, false), F_CANON_NAN, false, false);
    expect_special(div(CLS_INF,  CLS_QNAN, false), F_CANON_NAN, false, false);
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    ::testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}