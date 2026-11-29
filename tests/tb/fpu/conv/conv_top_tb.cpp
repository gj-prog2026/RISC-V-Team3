#include <gtest/gtest.h>
#include "Vconv_top.h"
#include "verilated.h"

#include <cfenv>
#include <cstdint>
#include <cstring>
#include <deque>
#include <random>

namespace {

constexpr uint8_t OP_I2F = 0b1011;
constexpr uint8_t NX     = 0x01;

enum Rm : uint8_t { RNE = 0, RTZ = 1, RDN = 2, RUP = 3, RMM = 4 };
const uint8_t ALL_RM[] = {RNE, RTZ, RDN, RUP, RMM};

struct Ref {
    uint32_t bits;
    uint8_t  status;
};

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
    float ff = f;
    uint32_t bits;
    std::memcpy(&bits, &ff, 4);
    return {bits, status};
}

struct Op {
    uint32_t a;
    bool     is_unsigned;
    uint8_t  rm;
    uint8_t  tag;
};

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
        dut->op_i       = OP_I2F;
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

    void check(uint32_t a, bool is_unsigned, uint8_t rm) {
        Ref r = i2f_ref(a, !is_unsigned, rm);
        Out o = run_one({a, is_unsigned, rm, 0x15});
        EXPECT_EQ(o.result, r.bits) << std::hex << "a=0x" << a << (is_unsigned ? " wu" : " w")
                                    << " rm=" << int(rm) << " got 0x" << o.result << " want 0x" << r.bits;
        EXPECT_EQ(o.status, r.status) << std::hex << "a=0x" << a << (is_unsigned ? " wu" : " w")
                                      << " rm=" << int(rm) << " status";
    }

    void check_bits(uint32_t a, bool is_unsigned, uint8_t rm, uint32_t want, uint8_t want_status) {
        Out o = run_one({a, is_unsigned, rm, 0x15});
        EXPECT_EQ(o.result, want) << std::hex << "a=0x" << a << " rm=" << int(rm) << " got 0x" << o.result;
        EXPECT_EQ(o.status, want_status) << std::hex << "a=0x" << a << " rm=" << int(rm);
    }
};

TEST_F(ConvTopTest, IdleAfterReset) {
    EXPECT_FALSE(dut->out_valid_o);
    EXPECT_FALSE(dut->busy_o);
    EXPECT_TRUE(dut->in_ready_o);
}

TEST_F(ConvTopTest, LatencyIsTwoCycles) {
    int latency = 0;
    run_one({13, false, RNE, 1}, &latency);
    EXPECT_EQ(latency, 2);
}

TEST_F(ConvTopTest, KnownValues) {
    check_bits(0,           false, RNE, 0x00000000, 0);
    check_bits(0,           true,  RDN, 0x00000000, 0);
    check_bits(1,           false, RNE, 0x3F800000, 0);
    check_bits(0xFFFFFFFF,  false, RNE, 0xBF800000, 0);
    check_bits(13,          false, RNE, 0x41500000, 0);
    check_bits(0xFFFFFFFC,  false, RNE, 0xC0800000, 0);
    check_bits(0x80000000,  false, RNE, 0xCF000000, 0);
    check_bits(0x80000000,  true,  RNE, 0x4F000000, 0);
    check_bits(0xFFFFFFFF,  true,  RNE, 0x4F800000, NX);
    check_bits(0xFFFFFFFF,  true,  RTZ, 0x4F7FFFFF, NX);
    check_bits(0x01000001,  false, RNE, 0x4B800000, NX);
    check_bits(0x01000001,  false, RUP, 0x4B800001, NX);
    check_bits(0x01000003,  false, RNE, 0x4B800002, NX);
    check_bits(0x01000003,  false, RTZ, 0x4B800001, NX);
    check_bits(0x01000001,  false, RMM, 0x4B800001, NX);
}

TEST_F(ConvTopTest, ZeroAllModes) {
    for (uint8_t rm : ALL_RM)
        for (bool u : {false, true}) check_bits(0, u, rm, 0x00000000, 0);
}

TEST_F(ConvTopTest, DirectedAllModes) {
    const uint32_t vals[] = {
        1, 0xFFFFFFFF, 13, 0xFFFFFFFB, 0xFFFFFFFC, 0xFFFFFFFE, 0xFFFFFFF8,
        0x80000000, 0x7FFFFFFF, 0x00FFFFFF, 0x01000000, 0x01000001, 0x01000002,
        0x01000003, 0xFEFFFFFF, 0xFF000000, 0xFFFFFF80, 0x7FFFFFC0, 0x7FFFFF80,
        0x80000001, 0xFFFFFFFC, 0x12345678, 0x87654321};
    for (uint32_t a : vals)
        for (uint8_t rm : ALL_RM)
            for (bool u : {false, true}) check(a, u, rm);
}

TEST_F(ConvTopTest, PowersOfTwoAndNeighbours) {
    for (int k = 0; k < 32; k++)
        for (int d = -3; d <= 3; d++)
            for (uint8_t rm : ALL_RM)
                for (bool u : {false, true}) {
                    uint32_t p = 1u << k;
                    check(p + d, u, rm);
                    check(static_cast<uint32_t>(-static_cast<int64_t>(p)) + d, u, rm);
                }
}

TEST_F(ConvTopTest, Random) {
    std::mt19937 rng(12345);
    for (int i = 0; i < 100000; i++) {
        uint32_t a = rng();
        int shift = rng() % 32;
        if (rng() & 1) a >>= shift;
        check(a, rng() & 1, ALL_RM[rng() % 5]);
        if (::testing::Test::HasFailure()) break;
    }
}

TEST_F(ConvTopTest, TagPassesThrough) {
    for (uint8_t tag : {0x00, 0x01, 0x20, 0x2A, 0x3F}) {
        Out o = run_one({7, false, RNE, tag});
        EXPECT_EQ(o.tag, tag);
    }
}

TEST_F(ConvTopTest, StreamWithRandomBackpressure) {
    std::mt19937 rng(777);
    const int N = 5000;
    std::deque<Op> to_send;
    std::deque<Op> in_flight;
    for (int i = 0; i < N; i++)
        to_send.push_back({static_cast<uint32_t>(rng()), static_cast<bool>(rng() & 1),
                           ALL_RM[rng() % 5], static_cast<uint8_t>(i & 0x3F)});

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
                Ref r = i2f_ref(exp.a, !exp.is_unsigned, exp.rm);
                EXPECT_EQ(now.tag, exp.tag) << "out of order";
                EXPECT_EQ(now.result, r.bits) << std::hex << "a=0x" << exp.a << " rm=" << int(exp.rm);
                EXPECT_EQ(now.status, r.status) << std::hex << "a=0x" << exp.a;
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

TEST_F(ConvTopTest, InReadyLowWhenOutputStalled) {
    drive({5, false, RNE, 1});
    tick();
    drive({6, false, RNE, 2});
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
    tick();
    dut->eval();
    EXPECT_FALSE(dut->out_valid_o);
}

TEST_F(ConvTopTest, FlushClearsInFlight) {
    drive({9, false, RNE, 3});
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

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    ::testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}