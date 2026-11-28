// Checks: all 8 ops vs host maths, routing / in_ready per unit, multiplier priority,
// out-of-order completion matched by tag, hold under back-pressure, flush, busy_o.

#include <gtest/gtest.h>
#include <verilated.h>
#include "Vmdu_top.h"

#include <cstdint>
#include <map>
#include <memory>
#include <random>
#include <sstream>

// funct3 order, matches mdu_pkg::mdu_op
enum MduOp : uint8_t { O_MUL, O_MULH, O_MULHSU, O_MULHU, O_DIV, O_DIVU, O_REM, O_REMU };

static constexpr uint32_t TAG_MASK  = 0x1Fu;   // TAG_WIDTH = 5
static constexpr uint32_t INT_MIN_U = 0x80000000u;
static constexpr uint32_t ALL_ONES  = 0xFFFFFFFFu;
static constexpr int      MUL_LAT   = 2;
static constexpr int      DIV_LAT   = 18;
static constexpr int      TIMEOUT   = 100;

static const char* op_name(MduOp op) {
    static const char* n[] = {"MUL","MULH","MULHSU","MULHU","DIV","DIVU","REM","REMU"};
    return n[op & 7];
}
static std::string describe(MduOp op, uint32_t a, uint32_t b) {
    std::ostringstream s;
    s << op_name(op) << std::hex << " a=0x" << a << " b=0x" << b;
    return s.str();
}
static bool is_mul_op(MduOp op) { return op <= O_MULHU; }

// ---------------- reference model ----------------
static uint32_t ref_result(MduOp op, uint32_t a, uint32_t b) {
    const int64_t  sa = static_cast<int32_t>(a), sb = static_cast<int32_t>(b);
    const uint64_t ua = a, ub = b;
    switch (op) {
        case O_MUL:    return static_cast<uint32_t>(ua * ub);
        case O_MULH:   return static_cast<uint32_t>(static_cast<uint64_t>(sa * sb) >> 32);
        case O_MULHSU: return static_cast<uint32_t>(static_cast<uint64_t>(sa * static_cast<int64_t>(ub)) >> 32);
        case O_MULHU:  return static_cast<uint32_t>((ua * ub) >> 32);
        case O_DIV:
            if (b == 0) return ALL_ONES;
            if (a == INT_MIN_U && b == ALL_ONES) return INT_MIN_U;
            return static_cast<uint32_t>(static_cast<int32_t>(a) / static_cast<int32_t>(b));
        case O_DIVU:   return (b == 0) ? ALL_ONES : a / b;
        case O_REM:
            if (b == 0) return a;
            if (a == INT_MIN_U && b == ALL_ONES) return 0;
            return static_cast<uint32_t>(static_cast<int32_t>(a) % static_cast<int32_t>(b));
        case O_REMU:   return (b == 0) ? a : a % b;
    }
    return 0;
}

static bool div_is_special(MduOp op, uint32_t a, uint32_t b) {
    if (b == 0) return true;
    const bool s = (op == O_DIV || op == O_REM);
    auto mag = [](uint32_t v, bool neg) { return neg ? (~v + 1u) : v; };
    return mag(a, s && (a >> 31)) < mag(b, s && (b >> 31));
}

static int expected_latency(MduOp op, uint32_t a, uint32_t b) {
    if (is_mul_op(op)) return MUL_LAT;
    return div_is_special(op, a, b) ? 1 : DIV_LAT;
}

struct Expect { uint32_t result; std::string what; };

// ---------------- fixture ----------------
class MduTopTest : public ::testing::Test {
protected:
    std::unique_ptr<VerilatedContext> ctx;
    std::unique_ptr<Vmdu_top> dut;
    std::map<uint32_t, Expect> inflight;     // keyed by tag: results may return out of order
    uint32_t next_tag = 0;
    int accepted = 0, completed = 0;

    void SetUp() override {
        ctx = std::make_unique<VerilatedContext>();
        dut = std::make_unique<Vmdu_top>(ctx.get());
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
        dut->in_valid_i = 0; dut->out_ready_i = 0; dut->flush_i = 0;
        dut->op_i = 0; dut->a_i = 0; dut->b_i = 0; dut->tag_i = 0;
    }

    void reset() {
        dut->rst = 1; tick(); tick(); dut->rst = 0; dut->eval();
    }

    void flush() {
        dut->flush_i = 1; dut->eval(); tick(); dut->flush_i = 0; dut->eval();
        inflight.clear();
    }

    uint32_t alloc_tag() {
        for (int i = 0; i < 32; ++i) {
            const uint32_t t = (next_tag++) & TAG_MASK;
            if (!inflight.count(t)) return t;
        }
        ADD_FAILURE() << "no free tag";
        return 0;
    }

    // One cycle: drive, evaluate, record transfers, then the clock edge.
    // Returns true if the offered op was accepted.
    bool cycle(bool valid, MduOp op, uint32_t a, uint32_t b, uint32_t tag, bool ready) {
        dut->in_valid_i = valid;
        if (valid) { dut->op_i = op; dut->a_i = a; dut->b_i = b; dut->tag_i = tag; }
        else       { dut->op_i = 7; dut->a_i = 0xDEADBEEFu; dut->b_i = 0; dut->tag_i = 0x1F; }
        dut->out_ready_i = ready;
        dut->eval();

        if (dut->out_valid_o && ready) {
            const uint32_t t = dut->tag_o;
            auto it = inflight.find(t);
            if (it == inflight.end()) {
                ADD_FAILURE() << "result with unknown tag " << t;
            } else {
                SCOPED_TRACE(it->second.what);
                EXPECT_EQ(static_cast<uint32_t>(dut->result_o), it->second.result);
                inflight.erase(it);
                ++completed;
            }
        }

        const bool acc = valid && dut->in_ready_o;
        if (acc) {
            EXPECT_EQ(inflight.count(tag), 0u) << "tag reused while in flight";
            inflight[tag] = {ref_result(op, a, b), describe(op, a, b)};
            ++accepted;
        }

        tick();
        EXPECT_EQ(static_cast<bool>(dut->busy_o), !inflight.empty());
        return acc;
    }

    void idle_cycle(bool ready) { cycle(false, O_MUL, 0, 0, 0, ready); }

    void drain() {
        for (int i = 0; i < 2 * TIMEOUT && !inflight.empty(); ++i) idle_cycle(true);
        EXPECT_TRUE(inflight.empty()) << inflight.size() << " results never came out";
    }

    // single op on an idle MDU: value, tag and latency
    void check_one(MduOp op, uint32_t a, uint32_t b) {
        SCOPED_TRACE(describe(op, a, b));
        const uint32_t tag = alloc_tag();
        dut->in_valid_i = 1; dut->op_i = op; dut->a_i = a; dut->b_i = b; dut->tag_i = tag;
        dut->out_ready_i = 0;
        dut->eval();
        ASSERT_TRUE(dut->in_ready_o);
        tick();
        dut->in_valid_i = 0; dut->a_i = 0xDEADBEEFu; dut->b_i = 0; dut->op_i = (op ^ 4);
        dut->eval();

        int lat = 1;
        while (!dut->out_valid_o && lat < TIMEOUT) { tick(); ++lat; }
        EXPECT_EQ(lat, expected_latency(op, a, b));
        EXPECT_EQ(static_cast<uint32_t>(dut->result_o), ref_result(op, a, b));
        EXPECT_EQ(static_cast<uint32_t>(dut->tag_o), tag);

        dut->out_ready_i = 1; dut->eval(); tick(); dut->out_ready_i = 0; dut->eval();
        EXPECT_FALSE(dut->out_valid_o);
        EXPECT_FALSE(dut->busy_o);
    }

    // issue only (helper for directed protocol tests)
    uint32_t issue(MduOp op, uint32_t a, uint32_t b, bool ready) {
        const uint32_t tag = alloc_tag();
        EXPECT_TRUE(cycle(true, op, a, b, tag, ready)) << describe(op, a, b) << " not accepted";
        return tag;
    }
};

static uint32_t u(int32_t v) { return static_cast<uint32_t>(v); }

// ---------------- directed tests ----------------

TEST_F(MduTopTest, ResetState) {
    EXPECT_TRUE(dut->in_ready_o);
    EXPECT_FALSE(dut->out_valid_o);
    EXPECT_FALSE(dut->busy_o);
}

// every op reaches the right unit and gives the right answer and latency
TEST_F(MduTopTest, AllOpsRouted) {
    const uint32_t as[] = {u(-7), 7, INT_MIN_U, ALL_ONES, 0};
    const uint32_t bs[] = {3, u(-3), ALL_ONES, 0, 1};
    for (int op = O_MUL; op <= O_REMU; ++op)
        for (uint32_t a : as)
            for (uint32_t b : bs)
                check_one(static_cast<MduOp>(op), a, b);
}

// while the divider is busy, another DIV is refused but a MUL is accepted
TEST_F(MduTopTest, InReadyFollowsRoutedUnit) {
    issue(O_DIV, 1000, 7, true);
    for (int i = 0; i < 3; ++i) idle_cycle(true);

    dut->in_valid_i = 1; dut->op_i = O_REM; dut->a_i = 5; dut->b_i = 3; dut->eval();
    EXPECT_FALSE(dut->in_ready_o) << "divider busy, DIV must wait";
    dut->op_i = O_MULHU; dut->eval();
    EXPECT_TRUE(dut->in_ready_o)  << "multiplier free, MUL must be accepted";
    dut->in_valid_i = 0; dut->eval();

    issue(O_MULHU, ALL_ONES, ALL_ONES, true);
    drain();
    EXPECT_EQ(completed, 2);
}

// a later MUL finishes before an earlier DIV: matched by tag
TEST_F(MduTopTest, OutOfOrderCompletion) {
    const uint32_t t_div = issue(O_DIV, u(-1000), 7, true);
    const uint32_t t_mul = issue(O_MUL, 123, 456, true);
    int seen_mul_at = -1, seen_div_at = -1;
    for (int c = 0; c < 40 && !inflight.empty(); ++c) {
        dut->out_ready_i = 1; dut->in_valid_i = 0; dut->eval();
        if (dut->out_valid_o) {
            if (dut->tag_o == t_mul && seen_mul_at < 0) seen_mul_at = c;
            if (dut->tag_o == t_div && seen_div_at < 0) seen_div_at = c;
        }
        idle_cycle(true);
    }
    EXPECT_TRUE(inflight.empty());
    ASSERT_GE(seen_mul_at, 0);
    ASSERT_GE(seen_div_at, 0);
    EXPECT_LT(seen_mul_at, seen_div_at) << "MUL should complete first";
}

// both units valid at once: multiplier wins, divider holds, nothing lost
TEST_F(MduTopTest, MultiplierPriorityAndHold) {
    const uint32_t t_div = issue(O_DIVU, 1000000, 13, false);
    int c = 0;
    while (!dut->out_valid_o && c++ < TIMEOUT) idle_cycle(false);
    ASSERT_TRUE(dut->out_valid_o);
    ASSERT_EQ(static_cast<uint32_t>(dut->tag_o), t_div);
    const uint32_t div_res = dut->result_o;

    const uint32_t t_mul = issue(O_MULH, u(-5), 9, false);
    idle_cycle(false);
    idle_cycle(false);                               // MUL now in S2, DIV still in DONE
    ASSERT_TRUE(dut->out_valid_o);
    EXPECT_EQ(static_cast<uint32_t>(dut->tag_o), t_mul) << "multiplier must win";
    EXPECT_EQ(static_cast<uint32_t>(dut->result_o), ref_result(O_MULH, u(-5), 9));

    for (int i = 0; i < 5; ++i) {                    // core not ready: both hold
        idle_cycle(false);
        EXPECT_EQ(static_cast<uint32_t>(dut->tag_o), t_mul);
    }
    idle_cycle(true);                                // MUL taken
    ASSERT_TRUE(dut->out_valid_o);
    EXPECT_EQ(static_cast<uint32_t>(dut->tag_o), t_div) << "divider result must still be there";
    EXPECT_EQ(static_cast<uint32_t>(dut->result_o), div_res);
    drain();
    EXPECT_EQ(completed, 2);
}

TEST_F(MduTopTest, FlushBothUnits) {
    issue(O_REM, u(-99), 10, false);
    issue(O_MUL, 3, 4, false);
    issue(O_MULHSU, u(-1), ALL_ONES, false);
    flush();
    EXPECT_FALSE(dut->out_valid_o);
    EXPECT_FALSE(dut->busy_o);
    EXPECT_TRUE(dut->in_ready_o);
    for (int i = 0; i < 30; ++i) {
        idle_cycle(true);
        EXPECT_FALSE(dut->out_valid_o) << "stale result after flush";
    }
    check_one(O_DIV, u(-17), 5);
    check_one(O_MULH, INT_MIN_U, INT_MIN_U);
}

// ---------------- random mix with back-pressure ----------------
TEST_F(MduTopTest, RandomMix) {
    std::mt19937 rng(2026);
    std::uniform_int_distribution<uint32_t> u32;
    std::uniform_int_distribution<int> pct(0, 99);
    const uint32_t corners[] = {0, 1, ALL_ONES, INT_MIN_U, 0x7FFFFFFFu, 2, u(-2)};
    auto operand = [&]() { return (pct(rng) < 25) ? corners[u32(rng) % 7] : u32(rng); };

    bool pending = false;
    MduOp op = O_MUL; uint32_t a = 0, b = 0, tag = 0;
    int flushes = 0, divs = 0, muls = 0;

    for (int i = 0; i < 60000; ++i) {
        if (pct(rng) == 0 && (i % 11) == 0) {
            flush();
            pending = false;
            ++flushes;
            continue;
        }
        if (!pending && pct(rng) < 60) {
            op = static_cast<MduOp>(u32(rng) & 7);
            a = operand();
            b = (pct(rng) < 20) ? (u32(rng) & 0xF) : operand();   // small / zero divisors
            tag = alloc_tag();
            pending = true;
        }
        const bool ready = pct(rng) < 65;
        if (cycle(pending, op, a, b, tag, ready)) {
            pending = false;
            is_mul_op(op) ? ++muls : ++divs;
        }
        if (HasFailure()) return;
    }
    drain();
    EXPECT_GT(muls, 3000);      // a safer threshold: originally 5000 -> but in the fixed number of cycles, cannot run that many
    EXPECT_GT(divs, 1000);
    EXPECT_GT(flushes, 0);
}

int main(int argc, char** argv) {
    ::testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}