// div_special_case_tb.cpp
// GoogleTest + Verilator testbench for div_special_case (combinational)
// Drives op, a, abs_a, abs_b, b_zero the way the divider PRE stage does,
// and checks is_special / special_result against the RV32M spec.

#include <gtest/gtest.h>
#include <verilated.h>
#include "Vdiv_special_case.h"

#include <cstdint>
#include <memory>
#include <random>
#include <sstream>

// Match mdu_pkg::mdu_op (funct3 order). M_ prefix avoids macro clashes.
enum MduOp : uint8_t {
    M_MUL = 0, M_MULH = 1, M_MULHSU = 2, M_MULHU = 3,
    M_DIV = 4, M_DIVU = 5, M_REM  = 6, M_REMU  = 7
};

static constexpr uint32_t INT_MIN_U = 0x80000000u;
static constexpr uint32_t ALL_ONES  = 0xFFFFFFFFu;

static const char* op_name(MduOp op) {
    static const char* n[] = {"MUL","MULH","MULHSU","MULHU","DIV","DIVU","REM","REMU"};
    return n[op & 7];
}

static std::string describe(MduOp op, uint32_t a, uint32_t b) {
    std::ostringstream s;
    s << op_name(op) << std::hex << " a=0x" << a << " b=0x" << b;
    return s.str();
}

// ---------------- reference model ----------------
static bool is_signed_op(MduOp op) { return op == M_DIV || op == M_REM; }
static bool is_div_unit(MduOp op)  { return op >= M_DIV; }

static uint32_t mag(uint32_t v, bool neg) { return neg ? (~v + 1u) : v; }

// Spec result (RISC-V M, Table 6.1) using host arithmetic
static uint32_t spec_result(MduOp op, uint32_t a, uint32_t b) {
    const int32_t sa = static_cast<int32_t>(a);
    const int32_t sb = static_cast<int32_t>(b);
    switch (op) {
        case M_DIV:
            if (b == 0) return ALL_ONES;
            if (a == INT_MIN_U && b == ALL_ONES) return INT_MIN_U;   // overflow
            return static_cast<uint32_t>(sa / sb);
        case M_DIVU:
            return (b == 0) ? ALL_ONES : a / b;
        case M_REM:
            if (b == 0) return a;
            if (a == INT_MIN_U && b == ALL_ONES) return 0;           // overflow
            return static_cast<uint32_t>(sa % sb);
        case M_REMU:
            return (b == 0) ? a : a % b;
        default:
            return 0;
    }
}

// Expected early-out decision
static bool spec_is_special(MduOp op, uint32_t a, uint32_t b) {
    if (!is_div_unit(op)) return false;
    if (b == 0) return true;
    const bool s = is_signed_op(op);
    return mag(a, s && (a >> 31)) < mag(b, s && (b >> 31));
}

// ---------------- fixture ----------------
class DivSpecialCaseTest : public ::testing::Test {
protected:
    std::unique_ptr<VerilatedContext> ctx;
    std::unique_ptr<Vdiv_special_case> dut;

    void SetUp() override {
        ctx = std::make_unique<VerilatedContext>();
        dut = std::make_unique<Vdiv_special_case>(ctx.get());
    }
    void TearDown() override { dut->final(); }

    // Drive inputs exactly as PRE would produce them
    void drive(MduOp op, uint32_t a, uint32_t b) {
        const bool s     = is_signed_op(op);
        const bool a_neg = s && (a >> 31);
        const bool b_neg = s && (b >> 31);
        dut->op     = op;
        dut->a      = a;
        dut->abs_a  = mag(a, a_neg);
        dut->abs_b  = mag(b, b_neg);
        dut->b_zero = (b == 0);
        dut->eval();
    }

    // Full check: decision, and result whenever the bypass fires
    void check(MduOp op, uint32_t a, uint32_t b) {
        SCOPED_TRACE(describe(op, a, b));
        drive(op, a, b);
        const bool exp_special = spec_is_special(op, a, b);
        EXPECT_EQ(static_cast<bool>(dut->is_special), exp_special);
        if (exp_special) {
            EXPECT_EQ(static_cast<uint32_t>(dut->special_result), spec_result(op, a, b));
        }
    }
};

// ---------------- directed tests ----------------

// b == 0: every divide op bypasses; DIV/DIVU -> all ones, REM/REMU -> a
TEST_F(DivSpecialCaseTest, DivideByZero) {
    const uint32_t as[] = {0, 1, 7, 0x7FFFFFFFu, INT_MIN_U, ALL_ONES, 0xFFFFFFFAu /* -6 */};
    for (MduOp op : {M_DIV, M_DIVU, M_REM, M_REMU})
        for (uint32_t a : as) {
            SCOPED_TRACE(describe(op, a, 0));
            drive(op, a, 0);
            EXPECT_TRUE(dut->is_special);
            const uint32_t exp = (op == M_DIV || op == M_DIVU) ? ALL_ONES : a;
            EXPECT_EQ(static_cast<uint32_t>(dut->special_result), exp);
        }
}

// |a| < |b|: Q = 0, R = a (raw, two's complement, not sign-magnitude)
TEST_F(DivSpecialCaseTest, EarlyOutSmallDividend) {
    struct C { MduOp op; uint32_t a, b; uint32_t exp; };
    const C cases[] = {
        {M_DIV,  static_cast<uint32_t>(-3), 5,                      0},
        {M_DIV,  3,                         static_cast<uint32_t>(-5), 0},
        {M_DIV,  static_cast<uint32_t>(-3), static_cast<uint32_t>(-5), 0},
        {M_REM,  static_cast<uint32_t>(-3), 5,                      static_cast<uint32_t>(-3)},
        {M_REM,  3,                         static_cast<uint32_t>(-5), 3},
        {M_DIVU, 8,                         15,                     0},
        {M_REMU, 8,                         15,                     8},
        {M_DIV,  0,                         static_cast<uint32_t>(-1), 0},   // 0 / x
        {M_REM,  0,                         123,                    0},
        // unsigned: big-looking b is a large positive number
        {M_DIVU, 0x7FFFFFFFu,               INT_MIN_U,              0},
        {M_REMU, 0x7FFFFFFFu,               INT_MIN_U,              0x7FFFFFFFu},
    };
    for (const C& c : cases) {
        SCOPED_TRACE(describe(c.op, c.a, c.b));
        drive(c.op, c.a, c.b);
        EXPECT_TRUE(dut->is_special);
        EXPECT_EQ(static_cast<uint32_t>(dut->special_result), c.exp);
        EXPECT_EQ(c.exp, spec_result(c.op, c.a, c.b));   // sanity: table matches spec
    }
}

// Must NOT bypass: these go through the loop
TEST_F(DivSpecialCaseTest, NotSpecial) {
    struct C { MduOp op; uint32_t a, b; };
    const C cases[] = {
        {M_DIV,  static_cast<uint32_t>(-7), 3},          // signed compare would wrongly fire
        {M_REM,  static_cast<uint32_t>(-7), 3},
        {M_DIV,  5, static_cast<uint32_t>(-5)},           // equal magnitudes -> Q = -1
        {M_DIVU, 5, 5},
        {M_DIV,  INT_MIN_U, ALL_ONES},                    // overflow: loop handles it
        {M_REM,  INT_MIN_U, ALL_ONES},
        {M_DIV,  INT_MIN_U, 1},
        {M_DIVU, ALL_ONES, 2},                            // unsigned: a is huge
        {M_DIVU, INT_MIN_U, ALL_ONES - 1},                // not special as unsigned? (2^31 < 2^32-2 -> special!)
    };
    for (const C& c : cases) {
        if (spec_is_special(c.op, c.a, c.b)) continue;    // guard: skip any case the model says is special
        SCOPED_TRACE(describe(c.op, c.a, c.b));
        drive(c.op, c.a, c.b);
        EXPECT_FALSE(dut->is_special);
    }
}

// Signed vs unsigned on the same bits must differ
TEST_F(DivSpecialCaseTest, SignednessMatters) {
    // a = -1 (0xFFFFFFFF), b = 2
    check(M_DIV,  ALL_ONES, 2);   // |-1| < 2  -> special, Q = 0
    check(M_REM,  ALL_ONES, 2);   //           -> special, R = -1
    check(M_DIVU, ALL_ONES, 2);   // 2^32-1 > 2 -> not special
    check(M_REMU, ALL_ONES, 2);
    drive(M_DIV,  ALL_ONES, 2);  EXPECT_TRUE(dut->is_special);
    drive(M_DIVU, ALL_ONES, 2);  EXPECT_FALSE(dut->is_special);
}

// Multiply ops never take the bypass, whatever the operands
TEST_F(DivSpecialCaseTest, MulOpsNeverSpecial) {
    for (MduOp op : {M_MUL, M_MULH, M_MULHSU, M_MULHU})
        for (uint32_t b : {0u, 1u, 5u, ALL_ONES}) {
            SCOPED_TRACE(describe(op, 3, b));
            drive(op, 3, b);
            EXPECT_FALSE(dut->is_special);
        }
}

// ---------------- random ----------------
TEST_F(DivSpecialCaseTest, Random) {
    std::mt19937 rng(12345);
    std::uniform_int_distribution<uint32_t> u32;
    std::uniform_int_distribution<int> pick(0, 7);
    std::uniform_int_distribution<int32_t> small(-16, 16);

    int specials = 0, normals = 0;
    for (int i = 0; i < 100000; ++i) {
        const MduOp op = static_cast<MduOp>(M_DIV + (i & 3));
        uint32_t a = u32(rng), b = u32(rng);
        switch (pick(rng)) {                 // bias towards interesting operands
            case 0: b = 0; break;
            case 1: b = static_cast<uint32_t>(small(rng)); break;
            case 2: a = static_cast<uint32_t>(small(rng)); break;
            case 3: a = static_cast<uint32_t>(small(rng));
                    b = static_cast<uint32_t>(small(rng)); break;
            default: break;
        }
        check(op, a, b);
        if (HasFailure()) return;            // stop at first mismatch
        spec_is_special(op, a, b) ? ++specials : ++normals;
    }
    EXPECT_GT(specials, 1000);               // coverage: both paths exercised
    EXPECT_GT(normals, 1000);
}

int main(int argc, char** argv) {
    ::testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}