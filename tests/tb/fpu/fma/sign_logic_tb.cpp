#include "Vfma_sign_logic.h"
#include "gtest/gtest.h"
#include "verilated.h"

Vfma_sign_logic* top;

// NOTE: port names below assume sign_a, sign_b, sign_c, neg_prod, neg_c ->
// sign_prod, sign_c_eff, eff_sub. Rename to match your sign_logic.sv if different.

class TestSignLogic:public ::testing::Test{
public:
    void set(bool sa, bool sb, bool sc, bool neg_prod, bool neg_c){
        top->sa   = sa;
        top->sb   = sb;
        top->sc   = sc;
        top->neg_prod = neg_prod;
        top->neg_c    = neg_c;
        top->eval();
    }
    void check(bool sign_prod, bool sign_c_eff, bool eff_sub) {
        EXPECT_EQ(top->sign_prod,  sign_prod);
        EXPECT_EQ(top->sign_c_eff, sign_c_eff);
        EXPECT_EQ(top->eff_sub,    eff_sub);
    }
};

// ---------------- fmadd: (+a)(+b) + (+c) ----------------
TEST_F(TestSignLogic, AllPositiveAdds) {            // + + + -> magnitudes add
    set(0, 0, 0, 0, 0);
    check(0, 0, 0);
}

TEST_F(TestSignLogic, NegProductPositiveC) {        // (-a)(+b) + c -> opposite signs
    set(1, 0, 0, 0, 0);
    check(1, 0, 1);
}

TEST_F(TestSignLogic, TwoNegativesMakePositive) {   // (-a)(-b) = + -> same sign as +c
    set(1, 1, 0, 0, 0);
    check(0, 0, 0);
}

TEST_F(TestSignLogic, NegativeCOnly) {              // a*b + (-c) -> subtract
    set(0, 0, 1, 0, 0);
    check(0, 1, 1);
}

TEST_F(TestSignLogic, BothNegative) {               // (-ab) + (-c) -> add, result negative
    set(1, 0, 1, 0, 0);
    check(1, 1, 0);
}

// ---------------- fmsub: a*b - c (neg_c = 1) ----------------
TEST_F(TestSignLogic, FmsubPositive) {              // 2*3 - 1 -> subtract
    set(0, 0, 0, 0, 1);
    check(0, 1, 1);
}

TEST_F(TestSignLogic, FmsubNegativeC) {             // a*b - (-c) = a*b + c -> add
    set(0, 0, 1, 0, 1);
    check(0, 0, 0);
}

// ---------------- fnmsub: -(a*b) + c (neg_prod = 1) ----------------
TEST_F(TestSignLogic, FnmsubPositive) {
    set(0, 0, 0, 1, 0);
    check(1, 0, 1);
}

TEST_F(TestSignLogic, FnmsubNegativeA) {            // -((-a)b) = +ab -> add with +c
    set(1, 0, 0, 1, 0);
    check(0, 0, 0);
}

// ---------------- fnmadd: -(a*b) - c (both flips) ----------------
TEST_F(TestSignLogic, FnmaddPositive) {             // -(ab) - c -> add magnitudes, negative
    set(0, 0, 0, 1, 1);
    check(1, 1, 0);
}

TEST_F(TestSignLogic, FnmaddAllNegative) {
    set(1, 1, 1, 1, 1);
    check(1, 0, 1);
}

// ---------------- exhaustive: all 32 input combinations ----------------
TEST_F(TestSignLogic, Exhaustive) {
    for (int i = 0; i < 32; i++) {
        bool sa = i & 1, sb = (i >> 1) & 1, sc = (i >> 2) & 1;
        bool np = (i >> 3) & 1, nc = (i >> 4) & 1;
        bool sp  = sa ^ sb ^ np;
        bool sce = sc ^ nc;
        set(sa, sb, sc, np, nc);
        EXPECT_EQ(top->sign_prod,  sp)        << "i=" << i;
        EXPECT_EQ(top->sign_c_eff, sce)       << "i=" << i;
        EXPECT_EQ(top->eff_sub,    sp ^ sce)  << "i=" << i;
    }
}

int main(int argc, char **argv) {
    top = new Vfma_sign_logic;
    testing::InitGoogleTest(&argc, argv);
    int res = RUN_ALL_TESTS();
    top->final();
    delete top;
    return res;
}