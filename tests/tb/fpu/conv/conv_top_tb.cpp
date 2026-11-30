#include <gtest/gtest.h>
#include "Vconv_top.h"
#include "verilated.h"

#include <cfenv>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <deque>
#include <random>

namespace {

constexpr uint8_t OP_F2I = 0b1010;
constexpr uint8_t OP_I2F = 0b1011;
constexpr uint8_t NX     = 0x01;
constexpr uint8_t NV     = 0x10;

enum Rm : uint8_t { RNE = 0, RTZ = 1, RDN = 2, RUP = 3, RMM = 4 };
const uint8_t ALL_RM[] = {RNE, RTZ, RDN, RUP, RMM};

struct Ref {
    uint32_t bits;
    uint8_t  status;
};

uint32_t f2b(float f) { uint32_t b; std::memcpy(&b, &f, 4); return b; }
float    b2f(uint32_t b) { float f; std::memcpy(&f, &b, 4); return f; }

// ---------------- I2F reference ----------------
Ref i2f_rmm_ref(uint32_t a, bool is_signed) {
    bool sign = is_signed && static_cast<int32_t>(a) < 0;
    uint64_t m = sign ? static_cast<uint64_t>(-static_cast<int64_t>(static_cast<int32_t>(a)))
                      : static_cast<uint64_t>(a);
    if (m == 0) return {0, 0};
    int len    = 64 - __builtin_clzll(m);
    int e_true = len - 1;
    int k      = len > 24 ? len - 24 : 0;
    uint64_t q   = k ? (m >> k) : (m << (24 - len));
    uint64_t rem = k ? (m & ((1ull << k) - 1)) : 0;
    if (k && rem >= (1ull << (k - 1))) q++;
    if (q == (1ull << 24)) { q >>= 1; e_true++; }
    uint32_t bits = (static_cast<uint32_t>(sign) << 31) | (static_cast<uint32_t>(127 + e_true) << 23)
                  | static_cast<uint32_t>(q & 0x7FFFFF);
    return {bits, static_cast<uint8_t>(rem ? NX : 0)};
}

Ref i2f_ref(uint32_t a, bool is_signed, uint8_t rm) {
    if (rm == RMM) return i2f_rmm_ref(a, is_signed);
    static const int fe[] = {FE_TONEAREST, FE_TOWARDZERO, FE_DOWNWARD, FE_UPWARD};
    fesetround(fe[rm]);
    feclearexcept(FE_ALL_EXCEPT);
    volatile float f;
    if (is_signed) { volatile int32_t v = static_cast<int32_t>(a); f = static_cast<float>(v); }
    else           { volatile uint32_t v = a;                       f = static_cast<float>(v); }
    uint8_t status = fetestexcept(FE_INEXACT) ? NX : 0;
    fesetround(FE_TONEAREST);
    return {f2b(f), status};
}

// ---------------- F2I reference (RISC-V Table 8.4) ----------------
double round_int(double x, uint8_t rm) {
    switch (rm) {
        case RNE: { fesetround(FE_TONEAREST);  double r = std::nearbyint(x); fesetround(FE_TONEAREST); return r; }
        case RTZ: return std::trunc(x);
        case RDN: return std::floor(x);
        case RUP: return std::ceil(x);
        default:  return std::round(x);   // RMM: ties away from zero
    }
}

Ref f2i_ref(uint32_t bits, bool is_signed, uint8_t rm) {
    float f = b2f(bits);
    const uint32_t hi = is_signed ? 0x7FFFFFFFu : 0xFFFFFFFFu;
    const uint32_t lo = is_signed ? 0x80000000u : 0x00000000u;
    if (std::isnan(f)) return {hi, NV};
    if (std::isinf(f)) return {f < 0 ? lo : hi, NV};

    double x = static_cast<double>(f);   // exact
    double r = round_int(x, rm);
    const double min = is_signed ? -2147483648.0 : 0.0;
    const double max = is_signed ?  2147483647.0 : 4294967295.0;
    if (r < min) return {lo, NV};
    if (r > max) return {hi, NV};

    uint32_t out = is_signed ? static_cast<uint32_t>(static_cast<int32_t>(static_cast<int64_t>(r)))
                             : static_cast<uint32_t>(static_cast<uint64_t>(r));
    return {out, static_cast<uint8_t>(r != x ? NX : 0)};
}

struct Op {
    bool     f2i;
    uint32_t a;
    bool     is_unsigned;
    uint8_t  rm;
    uint8_t  tag;
};

Ref ref_for(const Op& op) {
    return op.f2i ? f2i_ref(op.a, !op.is_unsigned, op.rm) : i2f_ref(op.a, !op.is_unsigned, op.rm);
}

struct Out {
    uint32_t result;
    uint8_t  status;
    uint8_t  tag;
};

}  // namespace

class ConvTopTest : public ::testing::Test {
protected:
    VerilatedContext* ctx = nullptr;
    Vconv_top*        dut = nullptr;

    void SetUp() override {
        ctx = new VerilatedContext;
        dut = new Vconv_top{ctx};
        idle();
        dut->out_ready_i = 1;
        dut->flush_i     = 0;
        dut->rst         = 1;
        tick();
        tick();
        dut->rst = 0;
        dut->eval();
    }

    void TearDown() override {
        dut->final();
        delete dut;
        delete ctx;
    }

    void tick() {
        dut->clk_i = 0;
        dut->eval();
        dut->clk_i = 1;
        dut->eval();
    }

    void idle() {
        dut->in_valid_i = 0;
        dut->operand_i  = 0;
        dut->op_i       = OP_I2F;
        dut->op_mod_i   = 0;
        dut->rnd_mode_i = RNE;
        dut->tag_i      = 0;
    }

    void drive(const Op& op) {
        dut->in_valid_i = 1;
        dut->operand_i  = op.a;
        dut->op_i       = op.f2i ? OP_F2I : OP_I2F;
        dut->op_mod_i   = op.is_unsigned;
        dut->rnd_mode_i = op.rm;
        dut->tag_i      = op.tag;
    }

    Out run_one(const Op& op, int* latency = nullptr) {
        drive(op);
        dut->eval();
        EXPECT_TRUE(dut->in_ready_o);
        tick();
        idle();
        int cycles = 1;
        dut->eval();
        while (!dut->out_valid_o && cycles < 20) {
            tick();
            cycles++;
            dut->eval();
        }
        EXPECT_TRUE(dut->out_valid_o) << "no result after " << cycles << " cycles";
        Out o{dut->result_o, static_cast<uint8_t>(dut->status_o), static_cast<uint8_t>(dut->tag_o)};
        tick();
        dut->eval();
        if (latency) *latency = cycles;
        return o;
    }

    void check(bool f2i, uint32_t a, bool is_unsigned, uint8_t rm) {
        Op op{f2i, a, is_unsigned, rm, 0x15};
        Ref r = ref_for(op);
        Out o = run_one(op);
        EXPECT_EQ(o.result, r.bits) << std::hex << (f2i ? "F2I" : "I2F") << " a=0x" << a
                                    << (is_unsigned ? " unsigned" : " signed") << " rm=" << int(rm)
                                    << " got 0x" << o.result << " want 0x" << r.bits;
        EXPECT_EQ(o.status, r.status) << std::hex << (f2i ? "F2I" : "I2F") << " a=0x" << a
                                      << (is_unsigned ? " unsigned" : " signed") << " rm=" << int(rm)
                                      << " status got 0x" << int(o.status) << " want 0x" << int(r.status);
    }

    void check_bits(bool f2i, uint32_t a, bool is_unsigned, uint8_t rm, uint32_t want, uint8_t want_status) {
        Out o = run_one({f2i, a, is_unsigned, rm, 0x15});
        EXPECT_EQ(o.result, want) << std::hex << (f2i ? "F2I" : "I2F") << " a=0x" << a << " rm=" << int(rm)
                                  << " got 0x" << o.result;
        EXPECT_EQ(o.status, want_status) << std::hex << (f2i ? "F2I" : "I2F") << " a=0x" << a
                                         << " rm=" << int(rm) << " status got 0x" << int(o.status);
    }
};

// ======================= handshake / pipeline =======================

TEST_F(ConvTopTest, IdleAfterReset) {
    EXPECT_FALSE(dut->out_valid_o);
    EXPECT_FALSE(dut->busy_o);
    EXPECT_TRUE(dut->in_ready_o);
}

TEST_F(ConvTopTest, LatencyIsTwoCycles) {
    int latency = 0;
    run_one({false, 13, false, RNE, 1}, &latency);
    EXPECT_EQ(latency, 2);
    run_one({true, f2b(13.0f), false, RNE, 2}, &latency);
    EXPECT_EQ(latency, 2);
}

TEST_F(ConvTopTest, TagPassesThrough) {
    for (uint8_t tag : {0x00, 0x01, 0x20, 0x2A, 0x3F}) {
        EXPECT_EQ(run_one({false, 7, false, RNE, tag}).tag, tag);
        EXPECT_EQ(run_one({true, f2b(7.0f), false, RNE, tag}).tag, tag);
    }
}

TEST_F(ConvTopTest, InReadyLowWhenOutputStalled) {
    drive({false, 5, false, RNE, 1});
    tick();
    drive({true, f2b(6.0f), false, RNE, 2});
    tick();
    dut->out_ready_i = 0;
    dut->eval();
    EXPECT_TRUE(dut->out_valid_o);
    EXPECT_FALSE(dut->in_ready_o);
    for (int i = 0; i < 5; i++) {
        tick();
        dut->eval();
        EXPECT_TRUE(dut->out_valid_o);
        EXPECT_EQ(dut->tag_o, 1);
    }
    idle();
    dut->out_ready_i = 1;
    dut->eval();
    EXPECT_EQ(dut->tag_o, 1);
    tick();
    dut->eval();
    EXPECT_TRUE(dut->out_valid_o);
    EXPECT_EQ(dut->tag_o, 2);
    EXPECT_EQ(dut->result_o, 6u);
    tick();
    dut->eval();
    EXPECT_FALSE(dut->out_valid_o);
}

TEST_F(ConvTopTest, FlushClearsInFlight) {
    drive({true, f2b(9.0f), false, RNE, 3});
    tick();
    idle();
    dut->flush_i = 1;
    tick();
    dut->flush_i = 0;
    dut->eval();
    EXPECT_FALSE(dut->out_valid_o);
    EXPECT_FALSE(dut->busy_o);
    for (int i = 0; i < 3; i++) {
        tick();
        dut->eval();
        EXPECT_FALSE(dut->out_valid_o);
    }
}

// ======================= I2F =======================

TEST_F(ConvTopTest, I2F_KnownValues) {
    check_bits(false, 0,          false, RNE, 0x00000000, 0);
    check_bits(false, 0,          true,  RDN, 0x00000000, 0);
    check_bits(false, 1,          false, RNE, 0x3F800000, 0);
    check_bits(false, 0xFFFFFFFF, false, RNE, 0xBF800000, 0);
    check_bits(false, 13,         false, RNE, 0x41500000, 0);
    check_bits(false, 0xFFFFFFFC, false, RNE, 0xC0800000, 0);
    check_bits(false, 0x80000000, false, RNE, 0xCF000000, 0);
    check_bits(false, 0x80000000, true,  RNE, 0x4F000000, 0);
    check_bits(false, 0xFFFFFFFF, true,  RNE, 0x4F800000, NX);
    check_bits(false, 0xFFFFFFFF, true,  RTZ, 0x4F7FFFFF, NX);
    check_bits(false, 0x01000001, false, RNE, 0x4B800000, NX);
    check_bits(false, 0x01000001, false, RUP, 0x4B800001, NX);
    check_bits(false, 0x01000003, false, RNE, 0x4B800002, NX);
    check_bits(false, 0x01000003, false, RTZ, 0x4B800001, NX);
    check_bits(false, 0x01000001, false, RMM, 0x4B800001, NX);
}

TEST_F(ConvTopTest, I2F_DirectedAllModes) {
    const uint32_t vals[] = {
        0, 1, 0xFFFFFFFF, 13, 0xFFFFFFFB, 0xFFFFFFFC, 0xFFFFFFFE, 0xFFFFFFF8,
        0x80000000, 0x7FFFFFFF, 0x00FFFFFF, 0x01000000, 0x01000001, 0x01000002,
        0x01000003, 0xFEFFFFFF, 0xFF000000, 0xFFFFFF80, 0x7FFFFFC0, 0x7FFFFF80,
        0x80000001, 0x12345678, 0x87654321};
    for (uint32_t a : vals)
        for (uint8_t rm : ALL_RM)
            for (bool u : {false, true}) check(false, a, u, rm);
}

TEST_F(ConvTopTest, I2F_PowersOfTwoAndNeighbours) {
    for (int k = 0; k < 32; k++)
        for (int d = -3; d <= 3; d++)
            for (uint8_t rm : ALL_RM)
                for (bool u : {false, true}) {
                    uint32_t p = 1u << k;
                    check(false, p + d, u, rm);
                    check(false, static_cast<uint32_t>(-static_cast<int64_t>(p)) + d, u, rm);
                }
}

TEST_F(ConvTopTest, I2F_Random) {
    std::mt19937 rng(12345);
    for (int i = 0; i < 100000; i++) {
        uint32_t a = rng();
        if (rng() & 1) a >>= rng() % 32;
        check(false, a, rng() & 1, ALL_RM[rng() % 5]);
        if (::testing::Test::HasFailure()) break;
    }
}

// ======================= F2I =======================

TEST_F(ConvTopTest, F2I_KnownValues) {
    // ordinary values and rounding
    check_bits(true, f2b(13.0f),  false, RNE, 13, 0);
    check_bits(true, f2b(1.0f),   false, RNE, 1, 0);
    check_bits(true, f2b(-1.0f),  false, RNE, 0xFFFFFFFF, 0);
    check_bits(true, f2b(2.5f),   false, RNE, 2, NX);
    check_bits(true, f2b(3.5f),   false, RNE, 4, NX);
    check_bits(true, f2b(-2.5f),  false, RNE, 0xFFFFFFFE, NX);
    check_bits(true, f2b(2.5f),   false, RMM, 3, NX);
    check_bits(true, f2b(-2.5f),  false, RMM, 0xFFFFFFFD, NX);
    check_bits(true, f2b(2.7f),   false, RTZ, 2, NX);
    check_bits(true, f2b(-2.7f),  false, RTZ, 0xFFFFFFFE, NX);
    check_bits(true, f2b(-2.3f),  false, RDN, 0xFFFFFFFD, NX);
    check_bits(true, f2b(2.3f),   false, RUP, 3, NX);
    check_bits(true, f2b(0.5f),   false, RNE, 0, NX);
    check_bits(true, f2b(1.5f),   false, RNE, 2, NX);
    // zeros
    check_bits(true, 0x00000000,  false, RNE, 0, 0);
    check_bits(true, 0x80000000,  false, RNE, 0, 0);
    check_bits(true, 0x80000000,  true,  RNE, 0, 0);
    // NaN / infinity
    check_bits(true, 0x7FC00000,  false, RNE, 0x7FFFFFFF, NV);
    check_bits(true, 0xFFC00000,  false, RNE, 0x7FFFFFFF, NV);
    check_bits(true, 0x7F800001,  true,  RNE, 0xFFFFFFFF, NV);
    check_bits(true, 0x7F800000,  false, RNE, 0x7FFFFFFF, NV);
    check_bits(true, 0xFF800000,  false, RNE, 0x80000000, NV);
    check_bits(true, 0x7F800000,  true,  RNE, 0xFFFFFFFF, NV);
    check_bits(true, 0xFF800000,  true,  RNE, 0x00000000, NV);
    // signed range edges
    check_bits(true, f2b(-2147483648.0f), false, RNE, 0x80000000, 0);
    check_bits(true, f2b(2147483648.0f),  false, RNE, 0x7FFFFFFF, NV);
    check_bits(true, f2b(2147483520.0f),  false, RNE, 0x7FFFFF80, 0);
    check_bits(true, f2b(-2147483904.0f), false, RNE, 0x80000000, NV);
    check_bits(true, f2b(3.0e9f),         false, RNE, 0x7FFFFFFF, NV);
    check_bits(true, f2b(-3.0e9f),        false, RNE, 0x80000000, NV);
    check_bits(true, f2b(1.0e20f),        false, RNE, 0x7FFFFFFF, NV);
    // unsigned range edges
    check_bits(true, f2b(4294967040.0f),  true,  RNE, 0xFFFFFF00, 0);
    check_bits(true, f2b(4294967296.0f),  true,  RNE, 0xFFFFFFFF, NV);
    check_bits(true, f2b(3.0e9f),         true,  RNE, 3000000000u, 0);
    check_bits(true, f2b(-1.0f),          true,  RNE, 0, NV);
    check_bits(true, f2b(-0.3f),          true,  RTZ, 0, NX);
    check_bits(true, f2b(-0.3f),          true,  RNE, 0, NX);
    check_bits(true, f2b(-0.7f),          true,  RNE, 0, NV);
    check_bits(true, f2b(-0.3f),          true,  RDN, 0, NV);
    // tiny values and subnormals
    check_bits(true, 0x00000001,  false, RUP, 1, NX);
    check_bits(true, 0x00000001,  false, RNE, 0, NX);
    check_bits(true, 0x80000001,  false, RDN, 0xFFFFFFFF, NX);
    check_bits(true, 0x80000001,  true,  RDN, 0, NV);
    check_bits(true, 0x80000001,  true,  RTZ, 0, NX);
    check_bits(true, f2b(1.0e-30f), false, RUP, 1, NX);
}

TEST_F(ConvTopTest, F2I_ExponentSweep) {
    const uint32_t mants[] = {0x000000, 0x000001, 0x400000, 0x400001, 0x200000, 0x600000,
                              0x7FFFFF, 0x3FFFFF, 0x123456, 0x7FFF80, 0x000080, 0x0000FF};
    for (uint32_t e = 0; e < 256; e++)
        for (uint32_t m : mants)
            for (uint32_t s : {0u, 1u})
                for (uint8_t rm : ALL_RM)
                    for (bool u : {false, true})
                        check(true, (s << 31) | (e << 23) | m, u, rm);
}

TEST_F(ConvTopTest, F2I_IntegerBoundaries) {
    const double vals[] = {2147483647.0, 2147483648.0, 4294967295.0, 4294967296.0,
                           -2147483648.0, -2147483649.0, 16777216.0, 16777217.0, 0.5, -0.5};
    for (double v : vals)
        for (int d = -4; d <= 4; d++) {
            uint32_t b = f2b(static_cast<float>(v)) + d;
            for (uint8_t rm : ALL_RM)
                for (bool u : {false, true}) check(true, b, u, rm);
        }
}

TEST_F(ConvTopTest, F2I_Random) {
    std::mt19937 rng(54321);
    std::uniform_int_distribution<int> exp_near(100, 165);
    for (int i = 0; i < 100000; i++) {
        uint32_t a = rng();
        if (rng() % 4) a = (a & 0x807FFFFF) | (static_cast<uint32_t>(exp_near(rng)) << 23);
        check(true, a, rng() & 1, ALL_RM[rng() % 5]);
        if (::testing::Test::HasFailure()) break;
    }
}

// ======================= mixed stream =======================

TEST_F(ConvTopTest, MixedStreamWithRandomBackpressure) {
    std::mt19937 rng(777);
    std::uniform_int_distribution<int> exp_near(110, 165);
    const int N = 10000;
    std::deque<Op> to_send;
    std::deque<Op> in_flight;
    for (int i = 0; i < N; i++) {
        bool f2i = rng() & 1;
        uint32_t a = rng();
        if (f2i && (rng() % 4)) a = (a & 0x807FFFFF) | (static_cast<uint32_t>(exp_near(rng)) << 23);
        to_send.push_back({f2i, a, static_cast<bool>(rng() & 1), ALL_RM[rng() % 5],
                           static_cast<uint8_t>(i & 0x3F)});
    }

    int received = 0;
    bool held = false;
    Out last{};
    for (int cycle = 0; cycle < 50 * N && received < N; cycle++) {
        if (!to_send.empty() && (rng() % 4)) drive(to_send.front());
        else idle();
        dut->out_ready_i = (rng() % 3) != 0;
        dut->eval();

        if (dut->out_valid_o) {
            Out now{dut->result_o, static_cast<uint8_t>(dut->status_o), static_cast<uint8_t>(dut->tag_o)};
            if (held) {
                EXPECT_EQ(now.result, last.result) << "result changed while stalled";
                EXPECT_EQ(now.tag, last.tag) << "tag changed while stalled";
            }
            if (dut->out_ready_i) {
                ASSERT_FALSE(in_flight.empty());
                Op exp = in_flight.front();
                in_flight.pop_front();
                Ref r = ref_for(exp);
                EXPECT_EQ(now.tag, exp.tag) << "out of order";
                EXPECT_EQ(now.result, r.bits) << std::hex << (exp.f2i ? "F2I" : "I2F") << " a=0x" << exp.a
                                              << " rm=" << int(exp.rm);
                EXPECT_EQ(now.status, r.status) << std::hex << (exp.f2i ? "F2I" : "I2F") << " a=0x" << exp.a;
                received++;
                held = false;
            } else {
                held = true;
                last = now;
            }
        } else {
            held = false;
        }

        if (dut->in_valid_i && dut->in_ready_o) {
            in_flight.push_back(to_send.front());
            to_send.pop_front();
        }
        tick();
        if (::testing::Test::HasFailure()) break;
    }
    EXPECT_EQ(received, N);
    idle();
    dut->out_ready_i = 1;
    tick();
    tick();
    dut->eval();
    EXPECT_FALSE(dut->busy_o);
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    ::testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}