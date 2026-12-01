#include "Vfma_top.h"
#include "gtest/gtest.h"
#include "verilated.h"

#include <cfenv>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <random>

Vfma_top* top;

// op_i encodings (match fma_op in fpu_pkg.sv)
constexpr uint8_t FMADD  = 0b00;   // op_mod 1 -> FMSUB
constexpr uint8_t FNMSUB = 0b01;   // op_mod 1 -> FNMADD
constexpr uint8_t ADD    = 0b10;   // op_mod 1 -> SUB
constexpr uint8_t MUL    = 0b11;

// rnd_mode encodings (match rnd_mode_e)
constexpr uint8_t RNE = 0b000;
constexpr uint8_t RTZ = 0b001;
constexpr uint8_t RDN = 0b010;
constexpr uint8_t RUP = 0b011;
constexpr uint8_t RMM = 0b100;

// status_o = {NV, DZ, OF, UF, NX}
constexpr uint8_t S_NV = 1u << 4;
constexpr uint8_t S_DZ = 1u << 3;
constexpr uint8_t S_OF = 1u << 2;
constexpr uint8_t S_UF = 1u << 1;
constexpr uint8_t S_NX = 1u << 0;
constexpr uint8_t S_NONE = 0;

// helper values
constexpr uint32_t CANON_NAN = 0x7FC00000;
constexpr uint32_t POS_ZERO  = 0x00000000;
constexpr uint32_t NEG_ZERO  = 0x80000000;
constexpr uint32_t ONE       = 0x3F800000;
constexpr uint32_t TWO       = 0x40000000;
constexpr uint32_t THREE     = 0x40400000;
constexpr uint32_t POS_INF   = 0x7F800000;
constexpr uint32_t NEG_INF   = 0xFF800000;
constexpr uint32_t POS_MAX   = 0x7F7FFFFF;   // largest finite
constexpr uint32_t QNAN      = 0x7FC00001;   // quiet NaN with payload
constexpr uint32_t F_SNAN      = 0x7F800001;   // signalling NaN

struct Out {
    uint32_t result;
    uint8_t  status;
};

// ---------- bit <-> float helpers ----------
static float    to_f(uint32_t u) { float f; std::memcpy(&f, &u, 4); return f; }
static uint32_t to_u(float f)    { uint32_t u; std::memcpy(&u, &f, 4); return u; }
static bool     is_nan_bits(uint32_t u) { return ((u >> 23) & 0xFF) == 0xFF && (u & 0x7FFFFF) != 0; }

// ---------- host reference (C: RNE, RTZ, RDN, RUP only; C has no RMM) ----------
static Out reference(uint8_t op, bool mod, uint8_t rm, uint32_t a, uint32_t b, uint32_t c) {
    static const int fe_mode[4] = {FE_TONEAREST, FE_TOWARDZERO, FE_DOWNWARD, FE_UPWARD};
    std::fesetround(fe_mode[rm]);
    std::feclearexcept(FE_ALL_EXCEPT);

    volatile float fa = to_f(a), fb = to_f(b), fc = to_f(c);   // volatile: stop compile-time folding
    volatile float r;
    switch (op) {
        case FMADD:  r = mod ? std::fmaf(fa, fb, -fc) : std::fmaf(fa, fb, fc);        break;
        case FNMSUB: r = mod ? std::fmaf(-fa, fb, -fc) : std::fmaf(-fa, fb, fc);      break;
        case ADD:    r = mod ? fa - fb : fa + fb;                                      break;
        default:     r = fa * fb;                                                      break;
    }

    int ex = std::fetestexcept(FE_ALL_EXCEPT);
    std::fesetround(FE_TONEAREST);

    uint8_t st = 0;
    if (ex & FE_INVALID)   st |= S_NV;
    if (ex & FE_DIVBYZERO) st |= S_DZ;
    if (ex & FE_OVERFLOW)  st |= S_OF;
    if (ex & FE_UNDERFLOW) st |= S_UF;
    if (ex & FE_INEXACT)   st |= S_NX;

        // RISC-V: inf * 0 in a fused op is invalid even if c is a quiet NaN (x86 doesn't flag it)
    auto is_inf  = [](uint32_t u) { return (u & 0x7FFFFFFF) == 0x7F800000; };
    auto is_zero = [](uint32_t u) { return (u & 0x7FFFFFFF) == 0; };
    if ((op == FMADD || op == FNMSUB) && ((is_inf(a) && is_zero(b)) || (is_zero(a) && is_inf(b))))
    st |= S_NV;
    return {to_u(r), st};
}

class TestFMA:public ::testing::Test{
public:
    // reset before every test so tests don't depend on each other
    void SetUp() override {
        top->in_valid_i  = 0;
        top->out_ready_i = 1;
        top->flush_i     = 0;
        top->rst = 1;
        tick(); tick();
        top->rst = 0;
        top->eval();
    }

    void tick() {
        top->clk = 0; top->eval();
        top->clk = 1; top->eval();
    }

    void drive(uint8_t op, bool mod, uint8_t rm, uint32_t a, uint32_t b, uint32_t c, uint8_t tag) {
        top->operands_i[0] = a;   // rs1
        top->operands_i[1] = b;   // rs2
        top->operands_i[2] = c;   // rs3
        top->op_i       = op;
        top->op_mod_i   = mod;
        top->rnd_mode_i = rm;
        top->tag_i      = tag;
    }

    // send one instruction, wait for it to come out, check latency and tag
    Out run(uint8_t op, bool mod, uint8_t rm, uint32_t a, uint32_t b, uint32_t c) {
        const uint8_t tag = 0x2A;
        drive(op, mod, rm, a, b, c, tag);
        top->in_valid_i  = 1;
        top->out_ready_i = 1;
        tick();                       // instruction captured into pipe_UX
        top->in_valid_i = 0;

        for (int cycles = 1; cycles <= 10; cycles++) {
            top->eval();
            if (top->out_valid_o) {
                EXPECT_EQ(cycles, 4) << "unexpected latency";
                EXPECT_EQ(top->tag_o, tag);
                Out o{top->result_o, (uint8_t)top->status_o};
                tick();               // hand the result over
                return o;
            }
            tick();
        }
        ADD_FAILURE() << "no result came out";
        return {0, 0};
    }

    // run on hardware and compare with the host reference
    void check_ref(uint8_t op, bool mod, uint8_t rm, uint32_t a, uint32_t b, uint32_t c) {
        Out hw = run(op, mod, rm, a, b, c);
        Out sw = reference(op, mod, rm, a, b, c);
        if (is_nan_bits(sw.result)) {
            EXPECT_EQ(hw.result, CANON_NAN) << "NaN result must be canonical";
        } else {
            EXPECT_EQ(hw.result, sw.result) << std::hex << "a=" << a << " b=" << b << " c=" << c;
        }
        EXPECT_EQ(hw.status, sw.status) << std::hex << "a=" << a << " b=" << b << " c=" << c;
    }

    void check(uint8_t op, bool mod, uint8_t rm, uint32_t a, uint32_t b, uint32_t c,
               uint32_t result, uint8_t status) {
        Out hw = run(op, mod, rm, a, b, c);
        EXPECT_EQ(hw.result, result);
        EXPECT_EQ(hw.status, status);
    }

    // after a flush: nothing may come out, and the pipeline must be empty
    void expect_no_output(int cycles) {
        for (int i = 0; i < cycles; i++) {
            top->eval();
            EXPECT_FALSE(top->out_valid_o) << "flushed op came out " << i << " cycles after flush";
            tick();
        }
        top->eval();
        EXPECT_FALSE(top->busy_o) << "pipeline not empty after flush";
    }
};

// ---------------- the four fused ops ----------------
TEST_F(TestFMA, Fmadd)  { check(FMADD,  0, RNE, TWO, THREE, ONE, 0x40E00000, S_NONE); }   //  2*3 + 1 =  7
TEST_F(TestFMA, Fmsub)  { check(FMADD,  1, RNE, TWO, THREE, ONE, 0x40A00000, S_NONE); }   //  2*3 - 1 =  5
TEST_F(TestFMA, Fnmsub) { check(FNMSUB, 0, RNE, TWO, THREE, ONE, 0xC0A00000, S_NONE); }   // -2*3 + 1 = -5
TEST_F(TestFMA, Fnmadd) { check(FNMSUB, 1, RNE, TWO, THREE, ONE, 0xC0E00000, S_NONE); }   // -2*3 - 1 = -7

// ---------------- fadd / fsub / fmul (operand_sel) ----------------
TEST_F(TestFMA, Fadd)   { check(ADD, 0, RNE, 0x3FC00000, 0x40100000, 0, 0x40700000, S_NONE); }  // 1.5 + 2.25 = 3.75
TEST_F(TestFMA, Fsub)   { check(ADD, 1, RNE, THREE, ONE, 0, TWO, S_NONE); }                     // 3 - 1 = 2
TEST_F(TestFMA, Fmul)   { check(MUL, 0, RNE, 0x3FC00000, 0x3FC00000, 0, 0x40100000, S_NONE); }  // 1.5 * 1.5 = 2.25
TEST_F(TestFMA, FaddZeroPlusSeven) {    // rule 5: product zero, c = rs2 (not rs3)
    check(ADD, 0, RNE, POS_ZERO, 0x40E00000, 0xDEADBEEF, 0x40E00000, S_NONE);
}

// ---------------- signs of zero ----------------
TEST_F(TestFMA, ExactCancelRNE)  { check(ADD, 1, RNE, ONE, ONE, 0, POS_ZERO, S_NONE); }   // 1 - 1 = +0
TEST_F(TestFMA, ExactCancelRDN)  { check(ADD, 1, RDN, ONE, ONE, 0, NEG_ZERO, S_NONE); }   // 1 - 1 = -0 in RDN
TEST_F(TestFMA, FmulPosZeroRDN)  { check(MUL, 0, RDN, POS_ZERO, ONE, 0, POS_ZERO, S_NONE); } // is_mul fix
TEST_F(TestFMA, FmulNegZero)     { check(MUL, 0, RNE, NEG_ZERO, ONE, 0, NEG_ZERO, S_NONE); }

// ---------------- special cases ----------------
TEST_F(TestFMA, InfTimesZeroIsInvalid) { check(FMADD, 0, RNE, POS_INF, POS_ZERO, ONE, CANON_NAN, S_NV); }
TEST_F(TestFMA, InfTimesZeroPlusQNaN)  { check(FMADD, 0, RNE, POS_INF, POS_ZERO, QNAN, CANON_NAN, S_NV); }
TEST_F(TestFMA, InfMinusInfIsInvalid)  { check(FMADD, 1, RNE, POS_INF, ONE, POS_INF, CANON_NAN, S_NV); }
TEST_F(TestFMA, QNaNInputQuiet)        { check(FMADD, 0, RNE, QNAN, ONE, ONE, CANON_NAN, S_NONE); }
TEST_F(TestFMA, SNaNInputInvalid)      { check(FMADD, 0, RNE, F_SNAN, ONE, ONE, CANON_NAN, S_NV); }
TEST_F(TestFMA, InfProduct)            { check(FMADD, 0, RNE, NEG_INF, TWO, ONE, NEG_INF, S_NONE); }
TEST_F(TestFMA, InfAddend)             { check(FMADD, 1, RNE, TWO, TWO, POS_INF, NEG_INF, S_NONE); }

// ---------------- overflow / underflow ----------------
TEST_F(TestFMA, OverflowRNE)  { check(MUL, 0, RNE, POS_MAX, TWO, 0, POS_INF, S_OF | S_NX); }
TEST_F(TestFMA, OverflowRTZ)  { check(MUL, 0, RTZ, POS_MAX, TWO, 0, POS_MAX, S_OF | S_NX); }
TEST_F(TestFMA, SubnormalResult)  { check_ref(MUL, 0, RNE, 0x1C800000, 0x1C800000, 0); }        // 2^-70 * 2^-70 = 2^-140, exact subnormal
TEST_F(TestFMA, SubnormalInexact) { check_ref(MUL, 0, RNE, 0x1CC00001, 0x1CC00001, 0); }        // ~2.25 * 2^-140, inexact subnormal -> UF
TEST_F(TestFMA, SubnormalInputs)  { check_ref(FMADD, 0, RNE, 0x00000123, 0x4B000000, 0x00400000); }  // subnormal a and c

// ---------------- RMM (C has no RMM, so directed only) ----------------
TEST_F(TestFMA, RMM_TieAway) {
    // 1 + 2^-24 is exactly halfway between 1 and the next float: RNE keeps 1, RMM rounds up
    check(ADD, 0, RMM, ONE, 0x33800000, 0, 0x3F800001, S_NX);
}
TEST_F(TestFMA, RNE_TieEven) {
    check(ADD, 0, RNE, ONE, 0x33800000, 0, ONE, S_NX);
}

// ---------------- cancellation (normaliser's big left shift) ----------------
TEST_F(TestFMA, HeavyCancellation) {
    // fmsub(1+2^-23, 1, 1) = 2^-23, exact
    check(FMADD, 1, RNE, 0x3F800001, ONE, ONE, 0x34000000, S_NONE);
}

// ---------------- c much bigger / much smaller than the product ----------------
TEST_F(TestFMA, CMuchBigger)  { check_ref(FMADD, 0, RNE, ONE, ONE, 0x4E800000); }   // 1 + 2^30
TEST_F(TestFMA, CMuchSmaller) { check_ref(FMADD, 0, RNE, 0x4E800000, ONE, ONE); }   // 2^30 + 1
TEST_F(TestFMA, CTinyRUP)     { check_ref(FMADD, 0, RUP, ONE, ONE, 0x00000001); }   // sticky must round up

// ---------------- random vs host, all ops, 4 C rounding modes ----------------
TEST_F(TestFMA, RandomAgainstHost) {
    std::mt19937 rng(12345);
    // mix random bits with "interesting" values so special cases get hit often
    const uint32_t interesting[] = {POS_ZERO, NEG_ZERO, ONE, 0xBF800000, POS_INF, NEG_INF,
                                    QNAN, F_SNAN, POS_MAX, 0x00000001, 0x007FFFFF, 0x00800000};
    auto pick = [&]() -> uint32_t {
        uint32_t r = rng();
        if ((r & 7) == 0) return interesting[rng() % (sizeof(interesting) / 4)];
        return rng();
    };

    int failures = 0;
    for (int i = 0; i < 20000 && failures < 20; i++) {
        uint8_t op = rng() % 4;
        bool    mod = (op == MUL) ? 0 : (rng() & 1);
        uint8_t rm = rng() % 4;                      // RNE..RUP
        uint32_t a = pick(), b = pick(), c = pick();

        Out hw = run(op, mod, rm, a, b, c);
        Out sw = reference(op, mod, rm, a, b, c);
        bool ok = is_nan_bits(sw.result) ? (hw.result == CANON_NAN) : (hw.result == sw.result);
        ok = ok && (hw.status == sw.status);
        if (!ok) {
            failures++;
            ADD_FAILURE() << std::hex << "op=" << int(op) << " mod=" << mod << " rm=" << int(rm)
                          << " a=" << a << " b=" << b << " c=" << c
                          << " hw=" << hw.result << "/" << int(hw.status)
                          << " ref=" << sw.result << "/" << int(sw.status);
        }
    }
}

// ---------------- pipelining: back-to-back instructions ----------------
TEST_F(TestFMA, BackToBack) {
    const uint32_t as[5] = {ONE, TWO, THREE, 0x40800000, 0x40A00000};   // 1..5
    top->out_ready_i = 1;
    int got = 0;
    for (int cycle = 0; cycle < 20 && got < 5; cycle++) {
        if (cycle < 5) {
            drive(MUL, 0, RNE, as[cycle], TWO, 0, cycle);   // n * 2, tag = n
            top->in_valid_i = 1;
            top->eval();
            EXPECT_TRUE(top->in_ready_o);
        } else {
            top->in_valid_i = 0;
        }
        top->eval();
        if (top->out_valid_o) {
            EXPECT_EQ(top->tag_o, got);                               // in order
            EXPECT_EQ(top->result_o, to_u(to_f(as[got]) * 2.0f));
            got++;
        }
        tick();
    }
    EXPECT_EQ(got, 5);
}

//        stall: out_ready low must not lose or duplicate results     //
TEST_F(TestFMA, StallHoldsResults) {
    // issue 3 instructions back to back
    for (int n = 0; n < 3; n++) {
        drive(MUL, 0, RNE, to_u(float(n + 1)), TWO, 0, n);   // (n+1) * 2, tag = n
        top->in_valid_i = 1;
        tick();
    }
    top->in_valid_i = 0;
    tick();                               // first result now waiting in stage 5

    top->out_ready_i = 0;                 // receiver blocks
    for (int i = 0; i < 5; i++) {
        top->eval();
        EXPECT_TRUE(top->out_valid_o);
        EXPECT_FALSE(top->in_ready_o);    // pipeline stalled
        EXPECT_EQ(top->tag_o, 0);         // same result held
        tick();
    }

    top->out_ready_i = 1;                 // release: results come out in order, none lost
    int got = 0;
    for (int i = 0; i < 10 && got < 3; i++) {
        top->eval();
        if (top->out_valid_o) {
            EXPECT_EQ(top->tag_o, got);
            EXPECT_EQ(top->result_o, to_u(float(got + 1) * 2.0f));
            got++;
        }
        tick();
    }
    EXPECT_EQ(got, 3);
}

//        flush: discard everything in flight        //

// ops in several stages are all discarded
TEST_F(TestFMA, FlushInFlight) {
    for (int n = 0; n < 3; n++) {                         // ops end up in stages N, A, X
        drive(MUL, 0, RNE, to_u(float(n + 1)), TWO, 0, n);
        top->in_valid_i = 1;
        tick();
    }
    top->in_valid_i = 0;
    top->eval();
    ASSERT_TRUE(top->busy_o) << "ops should be in flight before the flush";
    ASSERT_FALSE(top->out_valid_o);

    top->flush_i = 1;
    tick();
    top->flush_i = 0;

    expect_no_output(10);
    check(FMADD, 0, RNE, TWO, THREE, ONE, 0x40E00000, S_NONE);   // recovery: clean pipeline
}

// an op presented in the flush cycle is not accepted
TEST_F(TestFMA, FlushSameCycle) {
    drive(MUL, 0, RNE, THREE, TWO, 0, 0x15);
    top->in_valid_i = 1;
    top->flush_i    = 1;
    top->eval();
    EXPECT_FALSE(top->in_ready_o) << "in_ready_o must be low in a flush cycle";

    tick();
    top->in_valid_i = 0;
    top->flush_i    = 0;

    expect_no_output(10);
    check(FMADD, 0, RNE, TWO, THREE, ONE, 0x40E00000, S_NONE);
}

// a finished result stalled in stage R is discarded too
TEST_F(TestFMA, FlushStalledResult) {
    top->out_ready_i = 0;                                  // receiver blocked
    drive(MUL, 0, RNE, THREE, TWO, 0, 0x15);
    top->in_valid_i = 1;
    tick();
    top->in_valid_i = 0;

    top->eval();
    for (int i = 0; i < 10 && !top->out_valid_o; i++) { tick(); top->eval(); }
    ASSERT_TRUE(top->out_valid_o) << "result never reached stage R";
    tick(); top->eval();
    ASSERT_TRUE(top->out_valid_o) << "stalled result should still be held";

    top->flush_i = 1;
    tick();
    top->flush_i = 0;
    top->eval();
    EXPECT_FALSE(top->out_valid_o) << "stalled result survived the flush";
    EXPECT_FALSE(top->busy_o);

    top->out_ready_i = 1;
    expect_no_output(10);
    check(FMADD, 0, RNE, TWO, THREE, ONE, 0x40E00000, S_NONE);
}

int main(int argc, char **argv) {
    top = new Vfma_top;
    testing::InitGoogleTest(&argc, argv);
    int res = RUN_ALL_TESTS();
    top->final();
    delete top;
    return res;
}