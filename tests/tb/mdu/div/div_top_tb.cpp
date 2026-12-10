// Checks: results vs spec (host / and %), tag, latency (18 normal / 1 early-out),
// handshake, busy, hold-until-ready, flush, inputs only sampled at handshake.
#include <gtest/gtest.h>
#include <verilated.h>
#include "Vdiv_top.h"

#include <cstdint>
#include <memory>
#include <random>
#include <sstream>

enum DivOp { D_DIV, D_DIVU, D_REM, D_REMU };

static constexpr uint32_t INT_MIN_U   = 0x80000000u;
static constexpr uint32_t ALL_ONES    = 0xFFFFFFFFu;
static constexpr uint32_t TAG_MASK    = 0x1Fu;      // TAG_WIDTH = 5: change if mdu_pkg changes
static constexpr int      LAT_NORMAL  = 18;         // handshake + 16 ITER + POST
static constexpr int      LAT_SPECIAL = 1;          // handshake -> DONE
static constexpr int      TIMEOUT     = 100;

static const char* op_name(DivOp op) {
    static const char* n[] = {"DIV", "DIVU", "REM", "REMU"};
    return n[op];
}

static std::string describe(DivOp op, uint32_t a, uint32_t b) {
    std::ostringstream s;
    s << op_name(op) << std::hex << " a=0x" << a << " b=0x" << b;
    return s.str();
}

// ---------------- reference model ----------------
static bool is_signed_op(DivOp op) { return op == D_DIV || op == D_REM; }
static bool is_rem_op(DivOp op)    { return op == D_REM || op == D_REMU; }
static uint32_t mag(uint32_t v, bool neg) { return neg ? (~v + 1u) : v; }

static uint32_t spec_result(DivOp op, uint32_t a, uint32_t b) {
    const int32_t sa = static_cast<int32_t>(a);
    const int32_t sb = static_cast<int32_t>(b);
    switch (op) {
        case D_DIV:
            if (b == 0) return ALL_ONES;
            if (a == INT_MIN_U && b == ALL_ONES) return INT_MIN_U;
            return static_cast<uint32_t>(sa / sb);
        case D_DIVU:
            return (b == 0) ? ALL_ONES : a / b;
        case D_REM:
            if (b == 0) return a;
            if (a == INT_MIN_U && b == ALL_ONES) return 0;
            return static_cast<uint32_t>(sa % sb);
        case D_REMU:
            return (b == 0) ? a : a % b;
    }
    return 0;
}

// early-out taken? (b == 0 or |a| < |b|)
static bool expect_special(DivOp op, uint32_t a, uint32_t b) {
    if (b == 0) return true;
    const bool s = is_signed_op(op);
    return mag(a, s && (a >> 31)) < mag(b, s && (b >> 31));
}

struct Result { uint32_t value; uint32_t tag; int latency; };

// ---------------- fixture ----------------
class DivTopTest : public ::testing::Test {
protected:
    std::unique_ptr<VerilatedContext> ctx;
    std::unique_ptr<Vdiv_top> dut;

    void SetUp() override {
        ctx = std::make_unique<VerilatedContext>();
        dut = std::make_unique<Vdiv_top>(ctx.get());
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
        dut->is_rem      = 0;
        dut->a_signed    = 0;
        dut->b_signed    = 0;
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

    // what mdu_decode would give div_top
    void drive_op(DivOp op, uint32_t a, uint32_t b, uint32_t tag) {
        dut->is_rem   = is_rem_op(op);
        dut->a_signed = is_signed_op(op);
        dut->b_signed = is_signed_op(op);
        dut->a_i      = a;
        dut->b_i      = b;
        dut->tag_i    = tag & TAG_MASK;
    }

    // junk on every input after the handshake: the unit must not look at them
    void scramble(uint32_t tag) {
        dut->a_i      = 0xDEADBEEFu;
        dut->b_i      = 0;
        dut->tag_i    = (~tag) & TAG_MASK;
        dut->is_rem   = !dut->is_rem;
        dut->a_signed = !dut->a_signed;
        dut->b_signed = !dut->b_signed;
    }

    // handshake only (one edge), then scramble
    void issue(DivOp op, uint32_t a, uint32_t b, uint32_t tag) {
        ASSERT_TRUE(dut->in_ready_o) << "issue while not ready";
        drive_op(op, a, b, tag);
        dut->in_valid_i = 1;
        dut->eval();
        tick();
        dut->in_valid_i = 0;
        scramble(tag);
        dut->eval();
    }

    // wait for out_valid_o, counting edges since the handshake edge (already 1)
    int wait_valid(int cycles = 1) {
        while (!dut->out_valid_o && cycles < TIMEOUT) { tick(); ++cycles; }
        return dut->out_valid_o ? cycles : -1;
    }

    void accept() {
        dut->out_ready_i = 1;
        dut->eval();
        tick();
        dut->out_ready_i = 0;
        dut->eval();
    }

    Result run(DivOp op, uint32_t a, uint32_t b, uint32_t tag) {
        Result r{0, 0, -1};
        issue(op, a, b, tag);
        const int lat = wait_valid();
        if (lat < 0) { ADD_FAILURE() << "timeout waiting for out_valid_o"; return r; }
        r = {static_cast<uint32_t>(dut->result_o), static_cast<uint32_t>(dut->tag_o), lat};
        accept();
        return r;
    }

    void check(DivOp op, uint32_t a, uint32_t b, uint32_t tag = 0x15) {
        SCOPED_TRACE(describe(op, a, b));
        const Result r = run(op, a, b, tag);
        EXPECT_EQ(r.value, spec_result(op, a, b));
        EXPECT_EQ(r.tag, tag & TAG_MASK);
        EXPECT_EQ(r.latency, expect_special(op, a, b) ? LAT_SPECIAL : LAT_NORMAL);
        EXPECT_TRUE(dut->in_ready_o);
        EXPECT_FALSE(dut->busy_o);
        EXPECT_FALSE(dut->out_valid_o);
    }
};

static uint32_t u(int32_t v) { return static_cast<uint32_t>(v); }

// ---------------- directed tests ----------------

TEST_F(DivTopTest, ResetState) {
    EXPECT_TRUE(dut->in_ready_o);
    EXPECT_FALSE(dut->out_valid_o);
    EXPECT_FALSE(dut->busy_o);
}

TEST_F(DivTopTest, SignCombinations) {
    for (DivOp op : {D_DIV, D_REM}) {
        check(op, u(10),  u(3));
        check(op, u(-10), u(3));
        check(op, u(10),  u(-3));
        check(op, u(-10), u(-3));
        check(op, u(7),   u(-2));    // REM = +1: sign follows dividend
        check(op, u(-7),  u(2));     // REM = -1
    }
    check(D_DIVU, 10, 3);
    check(D_REMU, 10, 3);
}

TEST_F(DivTopTest, ExactAndEqual) {
    for (DivOp op : {D_DIV, D_DIVU, D_REM, D_REMU}) {
        check(op, 12, 3);            // exact: remainder 0 (fix-up path)
        check(op, 5, 5);             // equal magnitudes: not an early-out
        check(op, 1, 1);
        check(op, ALL_ONES, 1);
        check(op, 0x7FFFFFFFu, 1);
    }
    check(D_DIV, u(5), u(-5));       // Q = -1
    check(D_REM, u(-12), u(4));      // exact, negative dividend -> 0
}

TEST_F(DivTopTest, DivideByZero) {
    for (DivOp op : {D_DIV, D_DIVU, D_REM, D_REMU})
        for (uint32_t a : {0u, 1u, 6u, u(-6), INT_MIN_U, 0x7FFFFFFFu, ALL_ONES})
            check(op, a, 0);         // DIV* -> all ones, REM* -> a, latency 1
}

TEST_F(DivTopTest, Overflow) {
    check(D_DIV,  INT_MIN_U, ALL_ONES);   // INT_MIN, through the loop
    check(D_REM,  INT_MIN_U, ALL_ONES);   // 0
    check(D_DIVU, INT_MIN_U, ALL_ONES);   // unsigned: early-out, Q = 0
    check(D_REMU, INT_MIN_U, ALL_ONES);
    check(D_DIV,  INT_MIN_U, 1);
    check(D_DIV,  INT_MIN_U, u(-2));
    check(D_REM,  INT_MIN_U, 3);
}

TEST_F(DivTopTest, EarlyOut) {
    check(D_DIV,  u(-3), 5);
    check(D_REM,  u(-3), 5);              // R = a (two's complement)
    check(D_DIV,  3, u(-5));
    check(D_REM,  0, 123);
    check(D_DIVU, 8, 15);
    check(D_REMU, 8, 15);
    check(D_DIV,  u(-7), 3);              // |a| > |b|: must NOT early-out
    check(D_DIVU, ALL_ONES, 2);           // unsigned: huge a, not special
    check(D_DIV,  ALL_ONES, 2);           // signed: -1 / 2, special
}

TEST_F(DivTopTest, BusyAndReadyDuringIter) {
    issue(D_DIV, 100, 7, 1);
    for (int i = 0; i < 10; ++i) {
        EXPECT_TRUE(dut->busy_o);
        EXPECT_FALSE(dut->in_ready_o);
        EXPECT_FALSE(dut->out_valid_o);
        tick();
    }
    ASSERT_EQ(wait_valid(11), LAT_NORMAL);
    accept();
}

TEST_F(DivTopTest, HoldUntilReady) {
    issue(D_REM, u(-100), 7, 9);
    ASSERT_EQ(wait_valid(), LAT_NORMAL);
    const uint32_t res = dut->result_o, tag = dut->tag_o;
    for (int i = 0; i < 10; ++i) {        // core not ready: R2 must hold
        tick();
        EXPECT_TRUE(dut->out_valid_o);
        EXPECT_FALSE(dut->in_ready_o);
        EXPECT_EQ(static_cast<uint32_t>(dut->result_o), res);
        EXPECT_EQ(static_cast<uint32_t>(dut->tag_o), tag);
    }
    EXPECT_EQ(res, spec_result(D_REM, u(-100), 7));
    accept();
    EXPECT_TRUE(dut->in_ready_o);
}

TEST_F(DivTopTest, SpecialHoldUntilReady) {
    issue(D_DIV, 42, 0, 4);               // special: R2 loaded from the bypass
    ASSERT_EQ(wait_valid(), LAT_SPECIAL);
    for (int i = 0; i < 5; ++i) {         // must not be overwritten by div_post(stale R1)
        tick();
        EXPECT_EQ(static_cast<uint32_t>(dut->result_o), ALL_ONES);
        EXPECT_EQ(static_cast<uint32_t>(dut->tag_o), 4u);
    }
    accept();
}

TEST_F(DivTopTest, FlushMidIter) {
    issue(D_DIV, 100, 7, 3);
    for (int i = 0; i < 5; ++i) tick();
    dut->flush_i = 1; dut->eval(); tick(); dut->flush_i = 0; dut->eval();
    EXPECT_TRUE(dut->in_ready_o);
    EXPECT_FALSE(dut->busy_o);
    EXPECT_FALSE(dut->out_valid_o);
    for (int i = 0; i < 30; ++i) {        // no stale result may appear
        tick();
        EXPECT_FALSE(dut->out_valid_o);
    }
    check(D_REM, u(-17), 5, 6);           // next op still correct
}

TEST_F(DivTopTest, FlushInDone) {
    issue(D_DIVU, 1000, 9, 2);
    ASSERT_EQ(wait_valid(), LAT_NORMAL);
    dut->flush_i = 1; dut->eval(); tick(); dut->flush_i = 0; dut->eval();
    EXPECT_FALSE(dut->out_valid_o);
    EXPECT_TRUE(dut->in_ready_o);
    check(D_DIVU, 1000, 9, 7);
}

TEST_F(DivTopTest, BackToBackTags) {
    check(D_DIV,  u(-50), 7, 1);
    check(D_REMU, 0, 0, 2);               // special right after normal
    check(D_REM,  u(-50), 7, 3);          // normal right after special
    check(D_DIV,  INT_MIN_U, ALL_ONES, 4);
    check(D_DIVU, 3, 5, 5);
}

// ---------------- random ----------------
TEST_F(DivTopTest, Random) {
    std::mt19937 rng(2026);
    std::uniform_int_distribution<uint32_t> u32;
    std::uniform_int_distribution<int> pick(0, 9);
    std::uniform_int_distribution<int32_t> small(-20, 20);
    std::uniform_int_distribution<uint32_t> tagd(0, TAG_MASK);

    int specials = 0, normals = 0;
    for (int i = 0; i < 20000; ++i) {
        const DivOp op = static_cast<DivOp>(i & 3);
        uint32_t a = u32(rng), b = u32(rng);
        switch (pick(rng)) {
            case 0: b = 0; break;
            case 1: b = u(small(rng)); break;
            case 2: a = u(small(rng)); break;
            case 3: a = INT_MIN_U; break;
            case 4: b = ALL_ONES; break;
            case 5: b >>= (u32(rng) % 32); break;   // spread divisor sizes
            default: break;
        }
        check(op, a, b, tagd(rng));
        if (HasFailure()) return;
        expect_special(op, a, b) ? ++specials : ++normals;
    }
    EXPECT_GT(specials, 1000);
    EXPECT_GT(normals, 1000);
}

int main(int argc, char** argv) {
    ::testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}