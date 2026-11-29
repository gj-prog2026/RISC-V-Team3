// noncomp_top testbench: GoogleTest + Verilator
// Reference model follows RISC-V spec v2.2 copy (which obeys IEEE754-2008):
// fmin/fmax: any sNaN or both NaN -> canonical NaN; one qNaN -> other operand
#include <gtest/gtest.h>
#include <verilated.h>
#include "Vnoncomp_top.h"

#include <cstdint>
#include <cstring>
#include <cmath>
#include <random>
#include <vector>

//---------------- encodings (must match fpu_pkg) ----------------//
enum : uint8_t { OP_SGNJ = 6, OP_MINMAX = 7, OP_CMP = 8, OP_CLASSIFY = 9 };

enum : uint8_t {                      // funct3 on rnd_mode_i
    F3_SGNJ = 0, F3_SGNJN = 1, F3_SGNJX = 2,
    F3_MIN = 0, F3_MAX = 1,
    F3_LE = 0, F3_LT = 1, F3_EQ = 2,
    F3_CLASS = 1
};

constexpr uint32_t NV        = 1u << 4;   // status = {NV, DZ, OF, UF, NX}
constexpr uint32_t CANON_NAN = 0x7FC00000u;

//---------------- constants (F_ prefix: SNAN/QNAN clash with math.h) ----------------//
constexpr uint32_t F_PZERO      = 0x00000000u;
constexpr uint32_t F_NZERO      = 0x80000000u;
constexpr uint32_t F_PINF       = 0x7F800000u;
constexpr uint32_t F_NINF       = 0xFF800000u;
constexpr uint32_t F_QNAN       = 0x7FC00000u;
constexpr uint32_t F_QNAN_NEG   = 0xFFC00001u;
constexpr uint32_t F_SNAN       = 0x7F800001u;
constexpr uint32_t F_SNAN_NEG   = 0xFFA00000u;
constexpr uint32_t F_ONE        = 0x3F800000u;
constexpr uint32_t F_NONE       = 0xBF800000u;
constexpr uint32_t F_TWO        = 0x40000000u;
constexpr uint32_t F_MIN_SUB    = 0x00000001u;
constexpr uint32_t F_MAX_SUB    = 0x007FFFFFu;
constexpr uint32_t F_MIN_NORM   = 0x00800000u;
constexpr uint32_t F_MAX_NORM   = 0x7F7FFFFFu;

//----------------- reference model ----------------//
static float    as_f(uint32_t x) { float f; std::memcpy(&f, &x, 4); return f; }
static bool     sign_of(uint32_t x) { return x >> 31; }
static bool     is_nan(uint32_t x)  { return ((x >> 23) & 0xFF) == 0xFF && (x & 0x7FFFFF); }
static bool     is_snan(uint32_t x) { return is_nan(x) && !(x & 0x400000); }
static bool     is_zero(uint32_t x) { return (x & 0x7FFFFFFF) == 0; }

struct Out { uint32_t result; uint32_t status; };

static Out ref_sgnj(uint8_t f3, uint32_t a, uint32_t b) {
    uint32_t s;
    switch (f3) {
        case F3_SGNJ:  s = sign_of(b); break;
        case F3_SGNJN: s = !sign_of(b); break;
        default:       s = sign_of(a) ^ sign_of(b); break;
    }
    return { (s << 31) | (a & 0x7FFFFFFF), 0 };
}

static Out ref_cmp(uint8_t f3, uint32_t a, uint32_t b) {
    bool any_nan  = is_nan(a) || is_nan(b);
    bool any_snan = is_snan(a) || is_snan(b);
    float fa = as_f(a), fb = as_f(b);   // host compare: NaN -> false, +0 == -0
    bool r;
    uint32_t st;
    switch (f3) {
        case F3_LE: r = !any_nan && fa <= fb; st = any_nan  ? NV : 0; break;
        case F3_LT: r = !any_nan && fa <  fb; st = any_nan  ? NV : 0; break;
        default:    r = !any_nan && fa == fb; st = any_snan ? NV : 0; break;
    }
    return { r ? 1u : 0u, st };
}

static Out ref_minmax(uint8_t f3, uint32_t a, uint32_t b) {
    bool is_max = (f3 & 1);
    uint32_t st = (is_snan(a) || is_snan(b)) ? NV : 0;
    if (is_snan(a) || is_snan(b) || (is_nan(a) && is_nan(b))) return { CANON_NAN, st };
    if (is_nan(a)) return { b, st };
    if (is_nan(b)) return { a, st };
    if (is_zero(a) && is_zero(b)) {
        // -0 < +0 for min/max purposes
        bool a_smaller = sign_of(a);
        return { (is_max ? !a_smaller : a_smaller) ? a : b, st };
    }
    float fa = as_f(a), fb = as_f(b);
    if (fa == fb) return { a, st };      // equal non-zero values have identical bits
    bool a_smaller = fa < fb;
    return { (is_max ? !a_smaller : a_smaller) ? a : b, st };
}

static Out ref_class(uint32_t a) {
    bool s = sign_of(a);
    int bit;
    if (is_nan(a))                    bit = is_snan(a) ? 8 : 9;
    else switch (std::fpclassify(as_f(a))) {
        case FP_INFINITE:  bit = s ? 0 : 7; break;
        case FP_NORMAL:    bit = s ? 1 : 6; break;
        case FP_SUBNORMAL: bit = s ? 2 : 5; break;
        default:           bit = s ? 3 : 4; break;   // FP_ZERO
    }
    return { 1u << bit, 0 };
}

static Out ref_model(uint8_t op, uint8_t f3, uint32_t a, uint32_t b) {
    switch (op) {
        case OP_SGNJ:   return ref_sgnj(f3, a, b);
        case OP_MINMAX: return ref_minmax(f3, a, b);
        case OP_CMP:    return ref_cmp(f3, a, b);
        default:        return ref_class(a);
    }
}

//----------------- fixture ----------------//
class NoncompTest : public ::testing::Test {
protected:
    Vnoncomp_top* dut;
    std::mt19937  rng{12345};

    void SetUp() override {
        dut = new Vnoncomp_top;
        dut->clk_i = 0;
        dut->in_valid_i = 0;
        dut->out_ready_i = 1;
        dut->flush_i = 0;
        dut->rst = 1;
        tick(); tick();
        dut->rst = 0;
        dut->eval();
    }
    void TearDown() override { dut->final(); delete dut; }

    void tick() {
        dut->clk_i = 0; dut->eval();
        dut->clk_i = 1; dut->eval();
    }

    void drive(uint8_t op, uint8_t f3, uint32_t a, uint32_t b, uint32_t tag) {
        dut->op_i          = op;
        dut->rnd_mode_i    = f3;
        dut->operands_i[0] = a;
        dut->operands_i[1] = b;
        dut->operands_i[2] = rng();   // rs3 is never used: junk
        dut->tag_i         = tag;
    }

    // one op through the unit: handshake cycle, then result appears after the edge
    Out run(uint8_t op, uint8_t f3, uint32_t a, uint32_t b, uint32_t tag = 5) {
        drive(op, f3, a, b, tag);
        dut->in_valid_i  = 1;
        dut->out_ready_i = 1;
        dut->eval();
        EXPECT_TRUE(dut->in_ready_o) << "unit not ready for a new op";
        tick();
        dut->in_valid_i = 0;
        drive(op, f3, rng(), rng(), 0);   // scramble inputs: result must already be held
        dut->eval();
        EXPECT_TRUE(dut->out_valid_o) << "no result after one cycle";
        EXPECT_EQ(dut->tag_o, tag);
        Out o{ dut->result_o, dut->status_o };
        tick();                           // out_ready = 1: result leaves
        return o;
    }

    void check(uint8_t op, uint8_t f3, uint32_t a, uint32_t b) {
        Out exp = ref_model(op, f3, a, b);
        Out got = run(op, f3, a, b);
        EXPECT_EQ(got.result, exp.result)
            << std::hex << "op=" << int(op) << " f3=" << int(f3)
            << " a=0x" << a << " b=0x" << b;
        EXPECT_EQ(got.status, exp.status)
            << std::hex << "op=" << int(op) << " f3=" << int(f3)
            << " a=0x" << a << " b=0x" << b;
    }
};

static const std::vector<uint32_t> SPECIALS = {
    F_PZERO, F_NZERO, F_PINF, F_NINF, F_QNAN, F_QNAN_NEG, F_SNAN, F_SNAN_NEG,
    F_ONE, F_NONE, F_TWO, F_MIN_SUB, F_MAX_SUB, F_MIN_NORM, F_MAX_NORM,
    F_MIN_SUB | 0x80000000u, F_MAX_SUB | 0x80000000u,
    F_MIN_NORM | 0x80000000u, F_MAX_NORM | 0x80000000u,
    0x3FFFFFFFu, 0xC0000000u, 0x40400000u /* 3.0 */, 0xC0A00000u /* -5.0 */
};

//----------------- sign injection ----------------//
TEST_F(NoncompTest, SgnjPseudoInstructions) {
    EXPECT_EQ(run(OP_SGNJ, F3_SGNJ,  F_NONE, F_NONE).result, F_NONE);   // fmv.s
    EXPECT_EQ(run(OP_SGNJ, F3_SGNJN, F_ONE,  F_ONE ).result, F_NONE);   // fneg.s
    EXPECT_EQ(run(OP_SGNJ, F3_SGNJX, F_NONE, F_NONE).result, F_ONE);    // fabs.s
}

TEST_F(NoncompTest, SgnjKeepsNaNPayloadNoFlags) {
    Out o = run(OP_SGNJ, F3_SGNJN, F_SNAN, F_PZERO);
    EXPECT_EQ(o.result, F_SNAN | 0x80000000u);
    EXPECT_EQ(o.status, 0u);
}

//----------------- compare ----------------//
TEST_F(NoncompTest, CmpDirected) {
    EXPECT_EQ(run(OP_CMP, F3_LT, 0x40400000u, 0xC0A00000u).result, 0u);  // 3 < -5
    EXPECT_EQ(run(OP_CMP, F3_LT, 0xC0A00000u, 0x40400000u).result, 1u);  // -5 < 3
    EXPECT_EQ(run(OP_CMP, F3_LT, 0xC0400000u, 0xC0A00000u).result, 0u);  // -3 < -5
    EXPECT_EQ(run(OP_CMP, F3_LT, 0xC0400000u, 0xC0400000u).result, 0u);  // -3 < -3
    EXPECT_EQ(run(OP_CMP, F3_LE, 0xC0400000u, 0xC0400000u).result, 1u);  // -3 <= -3
    EXPECT_EQ(run(OP_CMP, F3_LT, F_NZERO, F_PZERO).result, 0u);          // -0 < +0
    EXPECT_EQ(run(OP_CMP, F3_EQ, F_NZERO, F_PZERO).result, 1u);          // -0 == +0
    EXPECT_EQ(run(OP_CMP, F3_LT, 0x3FFFFFFFu, F_TWO).result, 1u);        // carry across exp/mant
    EXPECT_EQ(run(OP_CMP, F3_LT, F_MAX_SUB, F_MIN_NORM).result, 1u);     // subnormal < normal
}

TEST_F(NoncompTest, CmpNaNFlags) {
    // feq: quiet with qNaN, NV with sNaN; flt/fle: NV with any NaN; result always 0
    Out o;
    o = run(OP_CMP, F3_EQ, F_QNAN, F_ONE); EXPECT_EQ(o.result, 0u); EXPECT_EQ(o.status, 0u);
    o = run(OP_CMP, F3_EQ, F_SNAN, F_ONE); EXPECT_EQ(o.result, 0u); EXPECT_EQ(o.status, NV);
    o = run(OP_CMP, F3_LT, F_ONE, F_QNAN); EXPECT_EQ(o.result, 0u); EXPECT_EQ(o.status, NV);
    o = run(OP_CMP, F3_LE, F_QNAN, F_QNAN); EXPECT_EQ(o.result, 0u); EXPECT_EQ(o.status, NV);
}

//---------------- min / max ----------------//
TEST_F(NoncompTest, MinMaxSignedZero) {
    EXPECT_EQ(run(OP_MINMAX, F3_MIN, F_NZERO, F_PZERO).result, F_NZERO);
    EXPECT_EQ(run(OP_MINMAX, F3_MIN, F_PZERO, F_NZERO).result, F_NZERO);
    EXPECT_EQ(run(OP_MINMAX, F3_MAX, F_NZERO, F_PZERO).result, F_PZERO);
    EXPECT_EQ(run(OP_MINMAX, F3_MAX, F_PZERO, F_NZERO).result, F_PZERO);
}

TEST_F(NoncompTest, MinMaxNaN) {
    Out o;
    o = run(OP_MINMAX, F3_MIN, F_QNAN, F_ONE);  EXPECT_EQ(o.result, F_ONE);     EXPECT_EQ(o.status, 0u);
    o = run(OP_MINMAX, F3_MAX, F_ONE, F_QNAN);  EXPECT_EQ(o.result, F_ONE);     EXPECT_EQ(o.status, 0u);
    o = run(OP_MINMAX, F3_MIN, F_QNAN, F_QNAN_NEG); EXPECT_EQ(o.result, CANON_NAN); EXPECT_EQ(o.status, 0u);
    o = run(OP_MINMAX, F3_MIN, F_SNAN, F_ONE);  EXPECT_EQ(o.result, CANON_NAN); EXPECT_EQ(o.status, NV);
    o = run(OP_MINMAX, F3_MAX, F_ONE, F_SNAN);  EXPECT_EQ(o.result, CANON_NAN); EXPECT_EQ(o.status, NV);
}

TEST_F(NoncompTest, MinMaxNegatives) {
    EXPECT_EQ(run(OP_MINMAX, F3_MIN, 0xC0400000u, 0xC0A00000u).result, 0xC0A00000u); // min(-3,-5) = -5
    EXPECT_EQ(run(OP_MINMAX, F3_MAX, 0xC0400000u, 0xC0A00000u).result, 0xC0400000u); // max(-3,-5) = -3
}

//---------------- classify ----------------//
TEST_F(NoncompTest, ClassifyEveryClass) {
    struct { uint32_t x; int bit; } cases[] = {
        {F_NINF, 0}, {F_NONE, 1}, {F_MAX_SUB | 0x80000000u, 2}, {F_NZERO, 3},
        {F_PZERO, 4}, {F_MIN_SUB, 5}, {F_ONE, 6}, {F_PINF, 7},
        {F_SNAN, 8}, {F_SNAN_NEG, 8}, {F_QNAN, 9}, {F_QNAN_NEG, 9},
        {F_MAX_NORM, 6}, {F_MIN_NORM, 6}, {F_MAX_SUB, 5}
    };
    for (auto& c : cases) {
        uint32_t junk_b = rng();      // fclass ignores rs2
        Out o = run(OP_CLASSIFY, F3_CLASS, c.x, junk_b);
        EXPECT_EQ(o.result, 1u << c.bit) << std::hex << "x=0x" << c.x;
        EXPECT_EQ(o.status, 0u);
    }
}

//---------------- random against the model ----------------//
TEST_F(NoncompTest, RandomAllOps) {
    std::uniform_int_distribution<int> pick(0, 1);
    std::uniform_int_distribution<size_t> spec(0, SPECIALS.size() - 1);
    auto operand = [&]() { return pick(rng) ? SPECIALS[spec(rng)] : uint32_t(rng()); };

    struct { uint8_t op; std::vector<uint8_t> f3s; } ops[] = {
        {OP_SGNJ,     {F3_SGNJ, F3_SGNJN, F3_SGNJX}},
        {OP_MINMAX,   {F3_MIN, F3_MAX}},
        {OP_CMP,      {F3_LE, F3_LT, F3_EQ}},
        {OP_CLASSIFY, {F3_CLASS}},
    };
    for (int i = 0; i < 50000; i++) {
        auto& o = ops[rng() % 4];
        uint8_t f3 = o.f3s[rng() % o.f3s.size()];
        check(o.op, f3, operand(), operand());
        if (HasFailure()) break;      // stop at the first mismatch
    }
}

TEST_F(NoncompTest, ClassifyOneHotRandom) {
    for (int i = 0; i < 20000; i++) {
        Out o = run(OP_CLASSIFY, F3_CLASS, rng(), rng());
        ASSERT_EQ(__builtin_popcount(o.result), 1) << std::hex << o.result;
    }
}

// ---------------- handshake ----------------
TEST_F(NoncompTest, HoldsResultWhenNotAccepted) {
    drive(OP_SGNJ, F3_SGNJN, F_ONE, F_ONE, 7);
    dut->in_valid_i = 1; dut->out_ready_i = 0; dut->eval();
    ASSERT_TRUE(dut->in_ready_o);
    tick();
    dut->in_valid_i = 1;              // a second op is waiting
    drive(OP_SGNJ, F3_SGNJ, F_TWO, F_PZERO, 9);
    for (int i = 0; i < 4; i++) {     // arbiter keeps refusing
        dut->eval();
        EXPECT_TRUE(dut->out_valid_o);
        EXPECT_FALSE(dut->in_ready_o) << "full and not draining: must stall";
        EXPECT_EQ(dut->result_o, F_NONE);
        EXPECT_EQ(dut->tag_o, 7u);
        tick();
    }
    dut->out_ready_i = 1; dut->eval();
    EXPECT_TRUE(dut->in_ready_o) << "draining: should accept in the same cycle";
    tick();                           // first leaves, second loads
    dut->in_valid_i = 0; dut->eval();
    EXPECT_TRUE(dut->out_valid_o);
    EXPECT_EQ(dut->result_o, F_TWO);
    EXPECT_EQ(dut->tag_o, 9u);
    tick();
    dut->eval();
    EXPECT_FALSE(dut->out_valid_o);
}

TEST_F(NoncompTest, BackToBack) {
    // a new op every cycle with out_ready held high: one result per cycle, no bubbles
    uint32_t xs[] = {F_ONE, F_TWO, F_NONE, 0x40400000u, 0xC0A00000u};
    dut->out_ready_i = 1;
    for (int i = 0; i < 5; i++) {
        drive(OP_SGNJ, F3_SGNJN, xs[i], F_PZERO, i);
        dut->in_valid_i = 1; dut->eval();
        ASSERT_TRUE(dut->in_ready_o);
        if (i > 0) {
            EXPECT_TRUE(dut->out_valid_o);
            EXPECT_EQ(dut->result_o, xs[i - 1] | 0x80000000u);
            EXPECT_EQ(dut->tag_o, uint32_t(i - 1));
        }
        tick();
    }
    dut->in_valid_i = 0; dut->eval();
    EXPECT_EQ(dut->result_o, xs[4] | 0x80000000u);
}

TEST_F(NoncompTest, FlushDropsResult) {
    drive(OP_CMP, F3_LT, F_ONE, F_TWO, 3);
    dut->in_valid_i = 1; dut->out_ready_i = 0; dut->eval();
    tick();
    dut->in_valid_i = 0; dut->eval();
    ASSERT_TRUE(dut->out_valid_o);
    dut->flush_i = 1; tick(); dut->flush_i = 0; dut->eval();
    EXPECT_FALSE(dut->out_valid_o);
    EXPECT_TRUE(dut->in_ready_o);
    EXPECT_FALSE(dut->busy_o);
}

TEST_F(NoncompTest, IdleAfterReset) {
    EXPECT_FALSE(dut->out_valid_o);
    EXPECT_FALSE(dut->busy_o);
    EXPECT_TRUE(dut->in_ready_o);
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    ::testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}