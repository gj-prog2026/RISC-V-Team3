// divsqrt_top_tb.cpp
#include <gtest/gtest.h>
#include <cfenv>
#include <cfloat>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <memory>
#include <random>
#include <sstream>
#include "Vdivsqrt_top.h"
#include "verilated.h"

#pragma STDC FENV_ACCESS ON

// ---- must match fpu_pkg ----
constexpr uint8_t OP_DIV  = 0x4;
constexpr uint8_t OP_SQRT = 0x5;
enum Rnd : uint8_t { RNE = 0, RTZ = 1, RDN = 2, RUP = 3, RMM = 4 };

constexpr uint32_t F_CANON_NAN = 0x7FC00000;
constexpr int      ITER_LATENCY = 1 + 13 + 1;   // handshake edge + 13 ITER + POST

// status_o = {NV, DZ, OF, UF, NX}
constexpr uint8_t ST_NV = 1 << 4, ST_DZ = 1 << 3, ST_OF = 1 << 2, ST_UF = 1 << 1, ST_NX = 1 << 0;

static uint32_t f2u(float f)    { uint32_t u; std::memcpy(&u, &f, 4); return u; }
static float    u2f(uint32_t u) { float f; std::memcpy(&f, &u, 4); return f; }
static bool     is_nan_bits(uint32_t u) { return ((u >> 23) & 0xFF) == 0xFF && (u & 0x7FFFFF); }

struct Result { uint32_t bits; uint8_t status; };

// ---------------- host reference ----------------
static int host_rnd(Rnd r) {
    switch (r) {
        case RTZ: return FE_TOWARDZERO;
        case RDN: return FE_DOWNWARD;
        case RUP: return FE_UPWARD;
        default:  return FE_TONEAREST;
    }
}

static Result reference(uint32_t a, uint32_t b, bool is_sqrt, Rnd rm) {
    std::fesetround(host_rnd(rm));
    std::feclearexcept(FE_ALL_EXCEPT);
    volatile float fa = u2f(a), fb = u2f(b);
    volatile float fr = is_sqrt ? sqrtf(fa) : fa / fb;
    int ex = std::fetestexcept(FE_ALL_EXCEPT);
    std::fesetround(FE_TONEAREST);

    uint8_t st = 0;
    if (ex & FE_INVALID)   st |= ST_NV;
    if (ex & FE_DIVBYZERO) st |= ST_DZ;
    if (ex & FE_OVERFLOW)  st |= ST_OF;
    if (ex & FE_UNDERFLOW) st |= ST_UF;
    if (ex & FE_INEXACT)   st |= ST_NX;

    uint32_t r = f2u(fr);
    if (is_nan_bits(r)) r = F_CANON_NAN;          // RISC-V returns canonical NaN
    return {r, st};
}

// ---------------- DUT harness ----------------
class DivSqrtTopTest : public ::testing::Test {
protected:
    std::unique_ptr<Vdivsqrt_top> dut;

    void SetUp() override {
        dut = std::make_unique<Vdivsqrt_top>();
        dut->clk = 0;
        dut->in_valid_i  = 0;
        dut->out_ready_i = 1;
        dut->flush_i     = 0;
        dut->op_mod_i    = 0;
        dut->operands_i[2] = 0;
        dut->rst = 1;
        tick(); tick();
        dut->rst = 0;
        dut->eval();
    }
    void TearDown() override { dut->final(); }

    void tick() {
        dut->clk = 0; dut->eval();
        dut->clk = 1; dut->eval();
        dut->clk = 0; dut->eval();
    }

    // issue one op and wait for its result; returns latency in clock edges
    Result run(uint32_t a, uint32_t b, bool is_sqrt, Rnd rm, uint8_t tag = 0x15,
               int* latency = nullptr) {
        for (int i = 0; i < 50 && !dut->in_ready_o; i++) tick();
        EXPECT_TRUE(dut->in_ready_o) << "unit never became ready";

        dut->operands_i[0] = a;
        dut->operands_i[1] = b;
        dut->op_i          = is_sqrt ? OP_SQRT : OP_DIV;
        dut->rnd_mode_i    = rm;
        dut->tag_i         = tag;
        dut->in_valid_i    = 1;
        dut->eval();
        tick();                                      // handshake edge
        dut->in_valid_i = 0;
        // scramble inputs: the unit must not read them after the handshake
        dut->operands_i[0] = 0xDEADBEEF;
        dut->operands_i[1] = 0x12345678;
        dut->op_i          = is_sqrt ? OP_DIV : OP_SQRT;
        dut->rnd_mode_i    = RUP;
        dut->tag_i         = 0;
        dut->eval();

        int edges = 1;
        while (!dut->out_valid_o && edges < 100) { tick(); edges++; }
        EXPECT_TRUE(dut->out_valid_o) << "no result after 100 cycles";
        EXPECT_EQ(dut->tag_o, tag) << "tag not carried through";
        if (latency) *latency = edges;

        Result r{dut->result_o, uint8_t(dut->status_o & 0x1F)};
        tick();                                      // consume (out_ready_i = 1)
        return r;
    }

    void check(uint32_t a, uint32_t b, bool is_sqrt, Rnd rm) {
        Result got = run(a, b, is_sqrt, rm);
        Result ref = reference(a, b, is_sqrt, rm);
        std::ostringstream ctx;
        ctx << std::hex << (is_sqrt ? "sqrt" : "div") << " a=0x" << a;
        if (!is_sqrt) ctx << " b=0x" << b;
        ctx << " rm=" << std::dec << int(rm)
            << std::hex << "  got=0x" << got.bits << " st=0x" << int(got.status)
            << "  ref=0x" << ref.bits << " st=0x" << int(ref.status);
        ASSERT_EQ(got.bits,   ref.bits)   << ctx.str();
        ASSERT_EQ(got.status, ref.status) << ctx.str();
    }
    void div(float a, float b, Rnd rm = RNE) { check(f2u(a), f2u(b), false, rm); }
    void sq(float a, Rnd rm = RNE)           { check(f2u(a), 0, true, rm); }
};

constexpr uint32_t F_QNAN = 0x7FC00001, F_SNAN = 0x7F800001;
constexpr uint32_t SUBN_MIN = 0x00000001, SUBN_MAX = 0x007FFFFF;

// ---------------- timing / handshake ----------------
TEST_F(DivSqrtTopTest, LatencyNormal) {
    int lat = 0;
    run(f2u(1.5f), f2u(1.25f), false, RNE, 0x15, &lat);
    EXPECT_EQ(lat, ITER_LATENCY);
    run(f2u(2.0f), 0, true, RNE, 0x15, &lat);
    EXPECT_EQ(lat, ITER_LATENCY);
}

TEST_F(DivSqrtTopTest, LatencySpecialIsOneCycle) {
    int lat = 0;
    run(f2u(1.0f), f2u(0.0f), false, RNE, 0x15, &lat);    // 1/0
    EXPECT_EQ(lat, 1);
}

TEST_F(DivSqrtTopTest, BusyAndNotReadyWhileWorking) {
    dut->operands_i[0] = f2u(1.0f); dut->operands_i[1] = f2u(3.0f);
    dut->op_i = OP_DIV; dut->rnd_mode_i = RNE; dut->tag_i = 1;
    dut->in_valid_i = 1; dut->eval(); tick(); dut->in_valid_i = 0; dut->eval();
    for (int i = 0; i < ITER_LATENCY - 1; i++) {
        EXPECT_TRUE(dut->busy_o);
        EXPECT_FALSE(dut->in_ready_o);
        EXPECT_FALSE(dut->out_valid_o);
        tick();
    }
    EXPECT_TRUE(dut->out_valid_o);
}

TEST_F(DivSqrtTopTest, HoldsResultUntilOutReady) {
    dut->out_ready_i = 0;
    dut->operands_i[0] = f2u(1.0f); dut->operands_i[1] = f2u(3.0f);
    dut->op_i = OP_DIV; dut->rnd_mode_i = RNE; dut->tag_i = 7;
    dut->in_valid_i = 1; dut->eval(); tick(); dut->in_valid_i = 0; dut->eval();
    while (!dut->out_valid_o) tick();
    uint32_t held = dut->result_o;
    for (int i = 0; i < 5; i++) {
        tick();
        EXPECT_TRUE(dut->out_valid_o);
        EXPECT_EQ(dut->result_o, held);
        EXPECT_FALSE(dut->in_ready_o);
    }
    dut->out_ready_i = 1; dut->eval(); tick();
    EXPECT_FALSE(dut->out_valid_o);
    EXPECT_TRUE(dut->in_ready_o);
    EXPECT_EQ(held, reference(f2u(1.0f), f2u(3.0f), false, RNE).bits);
}

TEST_F(DivSqrtTopTest, FlushDuringIter) {
    dut->operands_i[0] = f2u(1.0f); dut->operands_i[1] = f2u(3.0f);
    dut->op_i = OP_DIV; dut->rnd_mode_i = RNE; dut->tag_i = 3;
    dut->in_valid_i = 1; dut->eval(); tick(); dut->in_valid_i = 0; dut->eval();
    tick(); tick();
    dut->flush_i = 1; dut->eval(); tick(); dut->flush_i = 0; dut->eval();
    EXPECT_TRUE(dut->in_ready_o);
    EXPECT_FALSE(dut->busy_o);
    EXPECT_FALSE(dut->out_valid_o);
    check(f2u(2.0f), f2u(3.0f), false, RNE);              // still works afterwards
}

// ---------------- division ----------------
TEST_F(DivSqrtTopTest, DivBasic) {
    div(6.0f, 1.5f);   div(1.5f, 1.25f); div(1.0f, 3.0f);
    div(-7.0f, 2.0f);  div(1.25f, 1.5f); div(1.0f, 1.0f);
    div(FLT_MAX, 3.0f); div(1.0f, FLT_MAX);
}

TEST_F(DivSqrtTopTest, DivSpecials) {
    div(1.0f, 0.0f);  div(-1.0f, 0.0f); div(1.0f, -0.0f);
    div(0.0f, 0.0f);  div(INFINITY, INFINITY);
    div(INFINITY, 0.0f); div(INFINITY, 5.0f); div(-INFINITY, 5.0f);
    div(5.0f, INFINITY); div(0.0f, INFINITY); div(0.0f, -3.0f);
    check(F_QNAN, f2u(1.0f), false, RNE);
    check(f2u(1.0f), F_QNAN, false, RNE);
    check(F_SNAN, f2u(1.0f), false, RNE);
    check(F_QNAN, F_SNAN, false, RNE);
    check(F_QNAN, f2u(0.0f), false, RNE);
}

TEST_F(DivSqrtTopTest, DivOverflowAllModes) {
    for (Rnd rm : {RNE, RTZ, RDN, RUP}) {
        div(FLT_MAX, 0.5f, rm);
        div(-FLT_MAX, 0.25f, rm);
    }
}

TEST_F(DivSqrtTopTest, DivSubnormalResults) {
    for (Rnd rm : {RNE, RTZ, RDN, RUP}) {
        div(FLT_MIN, 3.0f, rm);
        div(FLT_MIN, 1e10f, rm);
        div(-FLT_MIN, 7.0f, rm);
        div(FLT_MIN, 1e30f, rm);                          // rounds to 0 or min subnormal
        check(SUBN_MAX, f2u(1.000001f), false, rm);
    }
}

TEST_F(DivSqrtTopTest, DivSubnormalInputs) {
    check(SUBN_MIN, f2u(1.0f), false, RNE);
    check(SUBN_MAX, f2u(0.5f), false, RNE);               // back into the normal range
    check(f2u(1.0f), SUBN_MIN, false, RNE);               // overflows
    check(f2u(1e-30f), SUBN_MAX, false, RNE);
    check(SUBN_MIN, SUBN_MAX, false, RNE);
}

// ---------------- square root ----------------
TEST_F(DivSqrtTopTest, SqrtBasic) {
    sq(4.0f); sq(2.0f); sq(0.25f); sq(9.0f); sq(3.0625f);
    sq(8.0f); sq(1e-30f); sq(FLT_MAX); sq(FLT_MIN);
}

TEST_F(DivSqrtTopTest, SqrtSpecials) {
    sq(0.0f); sq(-0.0f); sq(INFINITY); sq(-INFINITY);
    sq(-1.0f); sq(-FLT_MIN);
    check(F_QNAN, 0, true, RNE);
    check(F_SNAN, 0, true, RNE);
    check(f2u(4.0f), F_SNAN, true, RNE);                    // junk operand b must not raise NV
}

TEST_F(DivSqrtTopTest, SqrtSubnormalInputs) {
    for (Rnd rm : {RNE, RTZ, RDN, RUP}) {
        check(SUBN_MIN, 0, true, rm);
        check(SUBN_MAX, 0, true, rm);
        check(0x00012345, 0, true, rm);
    }
}

// ---------------- random ----------------
TEST_F(DivSqrtTopTest, DivRandom) {
    std::mt19937 rng(42);
    std::uniform_int_distribution<uint32_t> bits;
    const Rnd modes[] = {RNE, RTZ, RDN, RUP};
    for (int i = 0; i < 20000; i++)
        check(bits(rng), bits(rng), false, modes[i % 4]);
}

TEST_F(DivSqrtTopTest, DivRandomNearOne) {      // exponents close together: exercises pre-shift
    std::mt19937 rng(7);
    std::uniform_int_distribution<uint32_t> frac(0, 0x7FFFFF), e(120, 134), s(0, 1);
    const Rnd modes[] = {RNE, RTZ, RDN, RUP};
    for (int i = 0; i < 20000; i++) {
        uint32_t a = (s(rng) << 31) | (e(rng) << 23) | frac(rng);
        uint32_t b = (s(rng) << 31) | (e(rng) << 23) | frac(rng);
        check(a, b, false, modes[i % 4]);
    }
}

TEST_F(DivSqrtTopTest, SqrtRandom) {
    std::mt19937 rng(99);
    std::uniform_int_distribution<uint32_t> bits(0, 0x7F7FFFFF);   // positive finite
    const Rnd modes[] = {RNE, RTZ, RDN, RUP};
    for (int i = 0; i < 20000; i++)
        check(bits(rng), 0, true, modes[i % 4]);
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    ::testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}