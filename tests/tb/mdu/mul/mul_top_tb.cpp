// Checks: MUL/MULH/MULHSU/MULHU vs host 64-bit maths, latency 2, throughput 1/cycle,
// stall (S2 held, in_ready_o low), flush, busy_o, valid/ready protocol via a scoreboard.

#include <gtest/gtest.h>
#include <verilated.h>
#include "Vmul_top.h"

#include <cstdint>
#include <deque>
#include <memory>
#include <random>
#include <sstream>

enum MulOp { M_MUL, M_MULH, M_MULHSU, M_MULHU };

static constexpr uint32_t TAG_MASK = 0x1Fu;   // TAG_WIDTH = 5: change if mdu_pkg changes
static constexpr int      LATENCY  = 2;
static constexpr uint32_t INT_MIN_U = 0x80000000u;
static constexpr uint32_t ALL_ONES  = 0xFFFFFFFFu;

static const char* op_name(MulOp op) {
    static const char* n[] = {"MUL", "MULH", "MULHSU", "MULHU"};
    return n[op];
}

static std::string describe(MulOp op, uint32_t a, uint32_t b) {
    std::ostringstream s;
    s << op_name(op) << std::hex << " a=0x" << a << " b=0x" << b;
    return s.str();
}

// ---------------- reference model ----------------
static uint32_t ref_result(MulOp op, uint32_t a, uint32_t b) {
    const int64_t  sa = static_cast<int32_t>(a);
    const int64_t  sb = static_cast<int32_t>(b);
    const uint64_t ua = a, ub = b;
    switch (op) {
        case M_MUL:    return static_cast<uint32_t>(ua * ub);
        case M_MULH:   return static_cast<uint32_t>(static_cast<uint64_t>(sa * sb) >> 32);
        case M_MULHSU: return static_cast<uint32_t>(static_cast<uint64_t>(sa * static_cast<int64_t>(ub)) >> 32);
        case M_MULHU:  return static_cast<uint32_t>((ua * ub) >> 32);
    }
    return 0;
}

struct Expect { uint32_t result; uint32_t tag; std::string what; };

// ---------------- fixture ----------------
class MulTopTest : public ::testing::Test {
protected:
    std::unique_ptr<VerilatedContext> ctx;
    std::unique_ptr<Vmul_top> dut;
    std::deque<Expect> scoreboard;
    int accepted = 0, completed = 0;

    void SetUp() override {
        ctx = std::make_unique<VerilatedContext>();
        dut = std::make_unique<Vmul_top>(ctx.get());
        idle_inputs();
        reset();
    }
    void TearDown() override { dut->final(); }

    void tick() {
        dut->clk_i = 0; dut->eval();
        dut->clk_i = 1; dut->eval();
        dut->clk_i = 0; dut->eval();
    }

    void idle_inputs() {
        dut->in_valid_i  = 0;
        dut->out_ready_i = 0;
        dut->flush_i     = 0;
        dut->a_signed    = 0;
        dut->b_signed    = 0;
        dut->take_high   = 0;
        dut->a_i         = 0;
        dut->b_i         = 0;
        dut->tag_i       = 0;
    }

    void reset() {
        dut->rst = 1;
        tick(); tick();
        dut->rst = 0;
        dut->eval();
    }

    // what mdu_decode would give mul_top
    void drive_op(MulOp op, uint32_t a, uint32_t b, uint32_t tag) {
        dut->take_high = (op != M_MUL);
        dut->a_signed  = (op == M_MUL || op == M_MULH || op == M_MULHSU);
        dut->b_signed  = (op == M_MUL || op == M_MULH);
        dut->a_i       = a;
        dut->b_i       = b;
        dut->tag_i     = tag & TAG_MASK;
    }

    void scramble() {
        dut->a_i       = 0xDEADBEEFu;
        dut->b_i       = 0x12345678u;
        dut->take_high = !dut->take_high;
        dut->a_signed  = !dut->a_signed;
        dut->b_signed  = !dut->b_signed;
        dut->tag_i     = (~dut->tag_i) & TAG_MASK;
    }

    // One clock cycle with protocol bookkeeping.
    // Inputs are set, combinational outputs evaluated, transfers recorded, then the edge.
    // Returns true if the offered op was accepted this cycle.
    bool cycle(bool valid, MulOp op, uint32_t a, uint32_t b, uint32_t tag, bool ready) {
        dut->in_valid_i = valid;
        if (valid) drive_op(op, a, b, tag); else scramble();
        dut->out_ready_i = ready;
        dut->eval();

        if (dut->out_valid_o && ready) {
            if (scoreboard.empty()) {
                ADD_FAILURE() << "output transfer with nothing in flight";
            } else {
                const Expect e = scoreboard.front();
                scoreboard.pop_front();
                SCOPED_TRACE(e.what);
                EXPECT_EQ(static_cast<uint32_t>(dut->result_o), e.result);
                EXPECT_EQ(static_cast<uint32_t>(dut->tag_o), e.tag);
                ++completed;
            }
        }

        const bool acc = valid && dut->in_ready_o;
        if (acc) {
            scoreboard.push_back({ref_result(op, a, b), tag & TAG_MASK, describe(op, a, b)});
            ++accepted;
        }

        tick();
        EXPECT_EQ(static_cast<bool>(dut->busy_o), !scoreboard.empty());  // busy == ops in flight
        return acc;
    }

    void idle_cycle(bool ready) { cycle(false, M_MUL, 0, 0, 0, ready); }

    void drain() {
        for (int i = 0; i < 10 && !scoreboard.empty(); ++i) idle_cycle(true);
        EXPECT_TRUE(scoreboard.empty()) << scoreboard.size() << " results never came out";
    }

    // single op on an empty pipeline: value, tag and latency
    void check_one(MulOp op, uint32_t a, uint32_t b, uint32_t tag = 0x0A) {
        SCOPED_TRACE(describe(op, a, b));
        drive_op(op, a, b, tag);
        dut->in_valid_i = 1;
        dut->out_ready_i = 0;
        dut->eval();
        ASSERT_TRUE(dut->in_ready_o);
        tick();
        dut->in_valid_i = 0;
        scramble();
        dut->eval();

        int lat = 1;
        while (!dut->out_valid_o && lat < 10) { tick(); ++lat; }
        EXPECT_EQ(lat, LATENCY);
        EXPECT_EQ(static_cast<uint32_t>(dut->result_o), ref_result(op, a, b));
        EXPECT_EQ(static_cast<uint32_t>(dut->tag_o), tag & TAG_MASK);

        dut->out_ready_i = 1;
        dut->eval();
        tick();
        dut->out_ready_i = 0;
        dut->eval();
        EXPECT_FALSE(dut->out_valid_o);
        EXPECT_FALSE(dut->busy_o);
    }
};

static uint32_t u(int32_t v) { return static_cast<uint32_t>(v); }

// ---------------- directed tests ----------------

TEST_F(MulTopTest, ResetState) {
    EXPECT_TRUE(dut->in_ready_o);
    EXPECT_FALSE(dut->out_valid_o);
    EXPECT_FALSE(dut->busy_o);
}

TEST_F(MulTopTest, BasicSigns) {
    for (MulOp op : {M_MUL, M_MULH, M_MULHSU, M_MULHU}) {
        check_one(op, 6, 7);
        check_one(op, u(-6), 7);
        check_one(op, 6, u(-7));
        check_one(op, u(-6), u(-7));
        check_one(op, 0, ALL_ONES);
        check_one(op, 1, ALL_ONES);
    }
}

TEST_F(MulTopTest, Corners) {
    const uint32_t vals[] = {0, 1, 2, ALL_ONES, ALL_ONES - 1, INT_MIN_U, 0x7FFFFFFFu, 0x80000001u};
    for (MulOp op : {M_MUL, M_MULH, M_MULHSU, M_MULHU})
        for (uint32_t a : vals)
            for (uint32_t b : vals)
                check_one(op, a, b);
}

// The cases that separate the four ops on the same bits
TEST_F(MulTopTest, SignednessMatters) {
    // -1 x -1: MULH = 0 (product +1), MULHU = 0xFFFFFFFE, MULHSU = 0xFFFFFFFF
    check_one(M_MULH,   ALL_ONES, ALL_ONES);
    check_one(M_MULHU,  ALL_ONES, ALL_ONES);
    check_one(M_MULHSU, ALL_ONES, ALL_ONES);
    // INT_MIN x INT_MIN: MULH = 0x40000000, MULHU = 0x40000000, MULHSU = 0xC0000000
    check_one(M_MULH,   INT_MIN_U, INT_MIN_U);
    check_one(M_MULHU,  INT_MIN_U, INT_MIN_U);
    check_one(M_MULHSU, INT_MIN_U, INT_MIN_U);
    // MULHSU: negative a, large unsigned b
    check_one(M_MULHSU, u(-1), 0x80000000u);
    check_one(M_MULHSU, u(-3), 0xFFFFFFF0u);
}

// One op per cycle in, one result per cycle out
TEST_F(MulTopTest, BackToBackThroughput) {
    std::mt19937 rng(1);
    std::uniform_int_distribution<uint32_t> u32;
    for (int i = 0; i < 200; ++i) {
        const MulOp op = static_cast<MulOp>(i & 3);
        EXPECT_TRUE(cycle(true, op, u32(rng), u32(rng), i, true)) << "stalled at op " << i;
        if (i >= LATENCY) EXPECT_EQ(completed, i - LATENCY + 1);
    }
    drain();
    EXPECT_EQ(completed, 200);
}

// Core not ready: S2 holds, pipeline stops, nothing is lost or duplicated
TEST_F(MulTopTest, StallHoldsResult) {
    EXPECT_TRUE(cycle(true, M_MULH, u(-5), 9, 1, false));    // A -> S1
    EXPECT_TRUE(cycle(true, M_MUL,  12, 13, 2, false));      // B -> S1, A -> S2
    ASSERT_TRUE(dut->out_valid_o);
    const uint32_t held = dut->result_o;
    EXPECT_EQ(held, ref_result(M_MULH, u(-5), 9));

    for (int i = 0; i < 6; ++i) {                            // C offered but blocked
        EXPECT_FALSE(cycle(true, M_MULHU, ALL_ONES, 3, 3, false));
        EXPECT_TRUE(dut->out_valid_o);
        EXPECT_EQ(static_cast<uint32_t>(dut->result_o), held);
        EXPECT_EQ(static_cast<uint32_t>(dut->tag_o), 1u);
    }
    EXPECT_TRUE(cycle(true, M_MULHU, ALL_ONES, 3, 3, true)); // A leaves, C accepted
    drain();
    EXPECT_EQ(completed, 3);
}

TEST_F(MulTopTest, FlushClearsPipeline) {
    cycle(true, M_MUL,  3, 4, 1, false);
    cycle(true, M_MULH, 5, 6, 2, false);
    dut->flush_i = 1; dut->eval(); tick(); dut->flush_i = 0; dut->eval();
    scoreboard.clear();

    EXPECT_FALSE(dut->out_valid_o);
    EXPECT_FALSE(dut->busy_o);
    EXPECT_TRUE(dut->in_ready_o);
    for (int i = 0; i < 5; ++i) {                            // no stale result may appear
        idle_cycle(true);
        EXPECT_FALSE(dut->out_valid_o);
    }
    check_one(M_MULHSU, u(-7), 11);
}

// ---------------- random with random back-pressure ----------------
TEST_F(MulTopTest, RandomScoreboard) {
    std::mt19937 rng(2026);
    std::uniform_int_distribution<uint32_t> u32;
    std::uniform_int_distribution<int> pct(0, 99);
    const uint32_t corners[] = {0, 1, ALL_ONES, INT_MIN_U, 0x7FFFFFFFu, 2, ALL_ONES - 1};

    auto operand = [&]() {
        return (pct(rng) < 25) ? corners[u32(rng) % 7] : u32(rng);
    };

    bool pending = false;
    MulOp op = M_MUL; uint32_t a = 0, b = 0, tag = 0;
    int flushes = 0;

    for (int i = 0; i < 50000; ++i) {
        if (pct(rng) == 0 && i % 7 == 0) {                   // occasional flush
            dut->flush_i = 1; dut->eval(); tick(); dut->flush_i = 0; dut->eval();
            scoreboard.clear();
            pending = false;
            ++flushes;
            continue;
        }
        if (!pending && pct(rng) < 70) {                     // new op; held until accepted
            op = static_cast<MulOp>(u32(rng) & 3);
            a = operand(); b = operand(); tag = u32(rng);
            pending = true;
        }
        const bool ready = pct(rng) < 60;
        if (cycle(pending, op, a, b, tag, ready)) pending = false;
        if (HasFailure()) return;
    }
    drain();
    EXPECT_GT(accepted, 20000);
    EXPECT_GT(flushes, 0);
}

int main(int argc, char** argv) {
    ::testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}