#include "gtest/gtest.h"
#include "Vsign_extend.h"
#include "verilated.h"

Vsign_extend *top;

class TestSignExtend : public ::testing::Test {
public:
    void set(uint32_t instr, uint8_t immsrc) {
        // because the value here starts at bit 0 but the module requires starting at bit 7
        top->Instr_D = instr >> 7;
        top->ImmSrc_D = immsrc;
        top->eval();
    }

    uint32_t immext_val(void){
        return top->ImmExt_D;
    }
};

// chose to test sign extend negative number
// as positive numbers would pass the test even if not sign extended

// addi a1, a1, -1
TEST_F(TestSignExtend, I_Type) {
    set(0xfff58593, 0);
    EXPECT_EQ(immext_val(), 0xffffffff);
}

// sw t1, -12
TEST_F(TestSignExtend, S_Type) {
    set(0xfe612a23, 1);
    EXPECT_EQ(immext_val(), 0xfffffff4);
}

// bne a1, zero, -8
TEST_F(TestSignExtend, B_Type) {
    set(0xfe059ce3, 2);
    EXPECT_EQ(immext_val(), 0xfffffff8);
}

// jal ra, -2048
TEST_F(TestSignExtend, J_Type) {
    set(0x801ff0ef, 3);
    EXPECT_EQ(immext_val(), 0xfffff800);
}

// didn't specifically used a negative number here as there are no
// sign extensions for lui - just piecing different bits together
// lui a1, 0x10
TEST_F(TestSignExtend, U_Type) {
    set(0x000105b7, 4);
    EXPECT_EQ(immext_val(), 0x00010000);
}


int main(int argc, char **argv) {
    top = new Vsign_extend;
    testing::InitGoogleTest(&argc, argv);
    int res = RUN_ALL_TESTS();
    top->final();
    delete top;
    return res;
}