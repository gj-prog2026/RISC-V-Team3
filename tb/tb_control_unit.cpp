#include "gtest/gtest.h"
#include "Vcontrol_unit.h"
#include "verilated.h"

Vcontrol_unit *top;

class TestControlUnit : public ::testing::Test {
public:
    void set(uint8_t op, uint8_t funct3, bool funct7_5) {
        top->op = op;
        top->funct3 = funct3;
        top->funct7_5 = funct7_5;
        top->eval();
    }
};

TEST_F(TestControlUnit, Add) {
    set(0b0110011, 0b000, 0);
    EXPECT_EQ(top->RegWrite, 1);
    EXPECT_EQ(top->ALUCtrl, 0b0000);
}

TEST_F(TestControlUnit, Sub) {
    set(0b0110011, 0b000, 1);
    EXPECT_EQ(top->RegWrite, 1);
    EXPECT_EQ(top->ALUCtrl, 0b0001);
}

TEST_F(TestControlUnit, Sll) {
    set(0b0110011, 0b001, 0);
    EXPECT_EQ(top->RegWrite, 1);
    EXPECT_EQ(top->ALUCtrl, 0b0111);
}

TEST_F(TestControlUnit, Addi) {
    set(0b0010011, 0b000, 0);
    EXPECT_EQ(top->RegWrite, 1);
    EXPECT_EQ(top->ALUSrcB, 1);
    EXPECT_EQ(top->ALUCtrl, 0b0000);
}

TEST_F(TestControlUnit, Lw) {
    set(0b0000011, 0b010, 0);
    EXPECT_EQ(top->RegWrite, 1);
    EXPECT_EQ(top->ALUSrcB, 1);
    EXPECT_EQ(top->ResultSrc, 0b01);
}

TEST_F(TestControlUnit, Sw) {
    set(0b0100011, 0b010, 0);
    EXPECT_EQ(top->MemWrite, 1);
    EXPECT_EQ(top->ALUSrcB, 1);
    EXPECT_EQ(top->ImmSrc_D, 0b001);
}

TEST_F(TestControlUnit, Beq) {
    set(0b1100011, 0b000, 0);
    EXPECT_EQ(top->Branch, 1);
    EXPECT_EQ(top->ALUCtrl, 0b0001);
    EXPECT_EQ(top->ImmSrc_D, 0b010);
}

TEST_F(TestControlUnit, Jal) {
    set(0b1101111, 0b000, 0);
    EXPECT_EQ(top->Jump, 1);
    EXPECT_EQ(top->RegWrite, 1);
    EXPECT_EQ(top->ResultSrc, 0b10);
    EXPECT_EQ(top->ImmSrc_D, 0b011);
}

TEST_F(TestControlUnit, Jalr) {
    set(0b1100111, 0b000, 0);
    EXPECT_EQ(top->Jalr, 1);
    EXPECT_EQ(top->RegWrite, 1);
    EXPECT_EQ(top->ResultSrc, 0b10);
    EXPECT_EQ(top->ALUSrcB, 1);
}

TEST_F(TestControlUnit, Lui) {
    set(0b0110111, 0b000, 0);
    EXPECT_EQ(top->ImmSrc_D, 0b100);
    EXPECT_EQ(top->RegWrite, 0b1);
    EXPECT_EQ(top->ALUSrcA, 0b10);
    EXPECT_EQ(top->ALUSrcB, 1);
}

TEST_F(TestControlUnit, Auipc) {
    set(0b0010111, 0b000, 0);
    EXPECT_EQ(top->ImmSrc_D, 0b100);
    EXPECT_EQ(top->RegWrite, 0b1);
    EXPECT_EQ(top->ALUSrcA, 0b01);
    EXPECT_EQ(top->ALUSrcB, 1);
}

TEST_F(TestControlUnit, UnknownOpcode) {
    set(0b0000000, 0b000, 0);
    EXPECT_EQ(top->RegWrite, 0);
    EXPECT_EQ(top->ResultSrc, 0b00);
    EXPECT_EQ(top->MemWrite, 0);
    EXPECT_EQ(top->Jump, 0);
    EXPECT_EQ(top->Branch, 0);
    EXPECT_EQ(top->Jalr, 0);
    EXPECT_EQ(top->ALUCtrl, 0b0000);
    EXPECT_EQ(top->ALUSrcA, 0b00);
    EXPECT_EQ(top->ALUSrcB, 0);
    EXPECT_EQ(top->ImmSrc_D, 0b000);
}

int main(int argc, char **argv) {
    top = new Vcontrol_unit;
    testing::InitGoogleTest(&argc, argv);
    int res = RUN_ALL_TESTS();
    top->final();
    delete top;
    return res;
}