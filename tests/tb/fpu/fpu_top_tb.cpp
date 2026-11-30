#include "Vfpu_top.h"
#include "gtest/gtest.h"
#include "verilated.h"

#include <cstdint>
#include <map>

Vfpu_top* top;

// op_i encodings (fpu_op in fpu_pkg.sv)
constexpr uint8_t FMADD = 0,  FNMSUB = 1, ADD = 2,      MUL = 3;
constexpr uint8_t DIV   = 4,  SQRT   = 5;
constexpr uint8_t SGNJ  = 6,  MINMAX = 7, CMP = 8,      CLASSIFY = 9;
constexpr uint8_t F2I   = 10, I2F    = 11;

// rnd_mode_i
constexpr uint8_t RNE = 0b000;
constexpr uint8_t RTZ = 0b001;
// noncomp ops get the raw funct3 on rnd_mode_i
constexpr uint8_t F3_FEQ = 0b010;

constexpr uint8_t S_NONE = 0;

// FP32 values
constexpr uint32_t ONE   = 0x3F800000;
constexpr uint32_t TWO   = 0x40000000;
constexpr uint32_t THREE = 0x40400000;
constexpr uint32_t FOUR  = 0x40800000;
constexpr uint32_t FIVE  = 0x40A00000;
constexpr uint32_t SIX   = 0x40C00000;

struct Out {
    uint32_t result;
    uint8_t  status;
    uint8_t  tag;
};

class TestFPU : public ::testing::Test {
public:
    void SetUp() override {
        top->in_valid_i  = 0;
        top->out_ready_i = 1;
        top->flush_i     = 0;
        drive(FMADD, 0, RNE, 0, 0, 0, 0);
        top->rst_i = 1;
        tick(); tick();
        top->rst_i = 0;
        top->eval();
    }

    void tick() {
        top->clk_i = 0; top->eval();
        top->clk_i = 1; top->eval();
    }

    void drive(uint8_t op, bool mod, uint8_t rm, uint32_t a, uint32_t b, uint32_t c, uint8_t tag) {
        top->operands_i[0] = a;
        top->operands_i[1] = b;
        top->operands_i[2] = c;
        top->op_i       = op;
        top->op_mod_i   = mod;
        top->rnd_mode_i = rm;
        top->tag_i      = tag;
    }

    // present one op for one cycle; returns whether the FPU accepted it
    bool issue(uint8_t op, bool mod, uint8_t rm, uint32_t a, uint32_t b, uint32_t c, uint8_t tag) {
        drive(op, mod, rm, a, b, c, tag);
        top->in_valid_i = 1;
        top->eval();
        bool accepted = top->in_ready_o;
        tick();
        top->in_valid_i = 0;
        top->eval();
        return accepted;
    }

    // raise out_ready and wait for the next result (handshake included)
    bool next_result(Out& o, int max_cycles = 100) {
        top->out_ready_i = 1;
        for (int i = 0; i < max_cycles; i++) {
            top->eval();
            if (top->out_valid_o) {
                o = {top->result_o, (uint8_t)top->status_o, (uint8_t)top->tag_o};
                tick();
                return true;
            }
            tick();
        }
        return false;
    }

    // one op through the whole FPU, check result, status, tag, and that it ends idle
    void check_one(uint8_t op, bool mod, uint8_t rm, uint32_t a, uint32_t b, uint32_t c,
                   uint8_t tag, uint32_t exp_result, uint8_t exp_status) {
        ASSERT_TRUE(issue(op, mod, rm, a, b, c, tag)) << "op " << int(op) << " not accepted";
        Out o;
        ASSERT_TRUE(next_result(o)) << "no result for op " << int(op);
        EXPECT_EQ(o.tag, tag);
        EXPECT_EQ(o.result, exp_result) << std::hex << "op " << int(op) << " got " << o.result;
        EXPECT_EQ(o.status, exp_status);
        top->eval();
        EXPECT_FALSE(top->busy_o) << "FPU still busy after the result was taken";
    }
};

// ---------------- routing: each op reaches the right unit and comes back ----------------
TEST_F(TestFPU, RouteFmaAdd)  { check_one(ADD,  0, RNE,    0x3FC00000, 0x40100000, 0, 1, 0x40700000, S_NONE); } // 1.5 + 2.25
TEST_F(TestFPU, RouteFmaMul)  { check_one(MUL,  0, RNE,    0x3FC00000, 0x3FC00000, 0, 2, 0x40100000, S_NONE); } // 1.5 * 1.5
TEST_F(TestFPU, RouteDiv)     { check_one(DIV,  0, RNE,    SIX,  THREE, 0, 3, TWO, S_NONE); }                   // 6 / 3
TEST_F(TestFPU, RouteSqrt)    { check_one(SQRT, 0, RNE,    FOUR, 0,     0, 4, TWO, S_NONE); }                   // sqrt 4
TEST_F(TestFPU, RouteNoncomp) { check_one(CMP,  0, F3_FEQ, TWO,  TWO,   0, 5, 1,   S_NONE); }                   // feq 2, 2
TEST_F(TestFPU, RouteF2I)     { check_one(F2I,  0, RTZ,    THREE, 0,    0, 6, 3,   S_NONE); }                   // fcvt.w.s 3.0
TEST_F(TestFPU, RouteI2F)     { check_one(I2F,  0, RNE,    5,     0,    0, 7, FIVE, S_NONE); }                  // fcvt.s.w 5

// ---------------- in_ready_o follows the selected unit ----------------
TEST_F(TestFPU, InReadyPerUnit) {
    ASSERT_TRUE(issue(DIV, 0, RNE, SIX, THREE, 0, 20));     // divsqrt now busy

    drive(DIV, 0, RNE, SIX, THREE, 0, 21);
    top->in_valid_i = 1;
    top->eval();
    EXPECT_FALSE(top->in_ready_o) << "second DIV must stall while divsqrt is busy";

    drive(ADD, 0, RNE, ONE, ONE, 0, 22);                     // swap to an FMA op, same cycle
    top->eval();
    EXPECT_TRUE(top->in_ready_o) << "FADD must be accepted while divsqrt is busy";
    tick();
    top->in_valid_i = 0;
    top->eval();

    std::map<int, uint32_t> got;
    Out o;
    for (int n = 0; n < 2; n++) {
        ASSERT_TRUE(next_result(o));
        if (n == 0) EXPECT_EQ(o.tag, 22) << "FADD should overtake the DIV";
        got[o.tag] = o.result;
    }
    EXPECT_EQ(got[20], TWO);
    EXPECT_EQ(got[22], TWO);
    EXPECT_EQ(got.count(21), 0u) << "the stalled DIV must not have been accepted";
}

// ---------------- arbitration: all units waiting, nothing lost or duplicated ----------------
TEST_F(TestFPU, ArbitrationNoLoss) {
    top->out_ready_i = 0;                                    // core blocks the output
    ASSERT_TRUE(issue(ADD,  0, RNE,    ONE,   ONE, 0, 30));  // fma     -> 2.0
    ASSERT_TRUE(issue(CMP,  0, F3_FEQ, TWO,   TWO, 0, 31));  // noncomp -> 1
    ASSERT_TRUE(issue(F2I,  0, RTZ,    THREE, 0,   0, 32));  // conv    -> 3
    ASSERT_TRUE(issue(SQRT, 0, RNE,    FOUR,  0,   0, 33));  // divsqrt -> 2.0
    for (int i = 0; i < 40; i++) tick();                     // all four finish and wait

    top->eval();
    ASSERT_TRUE(top->out_valid_o);
    uint8_t held = top->tag_o;
    for (int i = 0; i < 5; i++) {                            // output must hold steady
        tick(); top->eval();
        EXPECT_TRUE(top->out_valid_o);
        EXPECT_EQ(top->tag_o, held) << "output changed during the stall";
    }

    std::map<int, uint32_t> got;
    Out o;
    for (int n = 0; n < 4; n++) {
        ASSERT_TRUE(next_result(o, 5)) << "result " << n << " missing";
        EXPECT_EQ(got.count(o.tag), 0u) << "tag " << int(o.tag) << " came out twice";
        got[o.tag] = o.result;
    }
    EXPECT_EQ(got[30], TWO);
    EXPECT_EQ(got[31], 1u);
    EXPECT_EQ(got[32], 3u);
    EXPECT_EQ(got[33], TWO);

    EXPECT_FALSE(next_result(o, 10)) << "unexpected extra result, tag " << int(o.tag);
    top->eval();
    EXPECT_FALSE(top->busy_o);
}

// ---------------- flush ----------------
TEST_F(TestFPU, FlushAllUnits) {
    top->out_ready_i = 0;
    ASSERT_TRUE(issue(DIV, 0, RNE,    SIX, THREE, 0, 40));
    ASSERT_TRUE(issue(ADD, 0, RNE,    ONE, ONE,   0, 41));
    ASSERT_TRUE(issue(CMP, 0, F3_FEQ, TWO, TWO,   0, 42));
    ASSERT_TRUE(issue(I2F, 0, RNE,    5,   0,     0, 43));
    tick(); tick();                                          // mix of in-flight and waiting
    top->eval();
    ASSERT_TRUE(top->busy_o);

    top->flush_i = 1;
    tick();
    top->flush_i = 0;
    top->eval();
    EXPECT_FALSE(top->busy_o)     << "units still busy after flush";
    EXPECT_FALSE(top->out_valid_o) << "a result survived the flush";

    Out o;
    EXPECT_FALSE(next_result(o, 60)) << "flushed op came out, tag " << int(o.tag);

    check_one(ADD, 0, RNE, ONE, ONE, 0, 44, TWO, S_NONE);   // recovery
}

TEST_F(TestFPU, FlushSameCycle) {
    drive(ADD, 0, RNE, ONE, ONE, 0, 50);
    top->in_valid_i = 1;
    top->flush_i    = 1;
    top->eval();
    EXPECT_FALSE(top->in_ready_o) << "in_ready_o must be low in a flush cycle";
    tick();
    top->in_valid_i = 0;
    top->flush_i    = 0;

    Out o;
    EXPECT_FALSE(next_result(o, 20)) << "op from the flush cycle came out";
    check_one(ADD, 0, RNE, ONE, ONE, 0, 51, TWO, S_NONE);
}

int main(int argc, char **argv) {
    top = new Vfpu_top;
    testing::InitGoogleTest(&argc, argv);
    int res = RUN_ALL_TESTS();
    top->final();
    delete top;
    return res;
}