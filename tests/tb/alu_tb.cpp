#include "gtest/gtest.h"
#include "Valu.h"
#include "verilated.h"
#include "verilated_vcd_c.h"

Valu *top;

class ALUTest : public ::testing::Test
{
public:

    uint32_t alu(uint32_t ALUop1, uint32_t ALUop2, uint8_t ALUctrl){
        top->ALUop1 = ALUop1;
        top->ALUop2 = ALUop2;
        top->ALUctrl = ALUctrl;
        top->eval();
        return top->ALUout;
    }

    //branch commands
    bool beq (uint32_t a, uint32_t b){ alu(a, b, 0b0001);
        return top->Z;}
    bool bne (uint32_t a, uint32_t b){ alu(a, b, 0b0001);
        return !top->Z;}
    bool blt (uint32_t a, uint32_t b){ alu(a, b, 0b0001);
        return top->N ^ top->V;}
    bool bge (uint32_t a, uint32_t b){ alu(a, b, 0b0001);
        return !(top->N ^ top->V);}
    bool bltu(uint32_t a, uint32_t b){ alu(a, b, 0b0001);
        return !top->C;}
    bool bgeu(uint32_t a, uint32_t b){ alu(a, b, 0b0001);
        return top->C;}
};

// 20 checks in total

TEST_F(ALUTest, Add)
{
    EXPECT_EQ(alu(0x00500513, 0x02337001, 0b0000), 0x02837514);
    EXPECT_EQ(alu(0xFFFFFFFF, 0x01, 0b0000), 0x0);           //wraps around
}

TEST_F(ALUTest, Sub)
{
    EXPECT_EQ(alu(0x05, 0x03, 0b0001), 0x2);
    EXPECT_EQ(alu(0x03, 0x05, 0b0001), 0xFFFFFFFE);         //negative result
}

TEST_F(ALUTest, Logic)
{
    EXPECT_EQ(alu(0x0C, 0x0A, 0b0010), 0x08);               //and
    EXPECT_EQ(alu(0x0C, 0x0A, 0b0011), 0x0E);               //or
    EXPECT_EQ(alu(0x0C, 0x0A, 0b0100), 0x06);               //xor
}

TEST_F(ALUTest, SetLessThan)
{
    EXPECT_EQ(alu(0xFFFFFFFF, 1, 0b0101), 1);               //-1 < 1 signed
    EXPECT_EQ(alu(0xFFFFFFFF, 1, 0b0110), 0);               //0xFFFFFFFF > 1 unsigned
}

TEST_F(ALUTest, Shifts)
{
    EXPECT_EQ(alu(0x01, 31, 0b0111), 0x80000000);
    EXPECT_EQ(alu(0x80000000, 4, 0b1000), 0x08000000);      //filled with 0
    EXPECT_EQ(alu(0x80000000, 4, 0b1001), 0xF8000000);      //filled with sign bit
}

TEST_F(ALUTest, Flags)
{
    alu(5, 5, 0b0001);
    EXPECT_EQ(top->Z, 1);

    alu(3, 5, 0b0001);
    EXPECT_EQ(top->N, 1);

    alu(0x7FFFFFFF, 1, 0b0000);                             //largest positive + 1
    EXPECT_EQ(top->V, 1);

    alu(0xFFFFFFFF, 1, 0b0000);
    EXPECT_EQ(top->C, 1);
}

TEST_F(ALUTest, Branches)
{
    EXPECT_TRUE (beq(7, 7));
    EXPECT_TRUE (blt(0x80000000, 0x7FFFFFFF));           //overflow case
    EXPECT_TRUE (bge(1, 0xFFFFFFFF));                    //1 >= -1
    EXPECT_TRUE (bltu(1, 0xFFFFFFFF));
}

int main(int argc, char **argv)
{
    Verilated::commandArgs(argc, argv);
    top = new Valu;

    testing::InitGoogleTest(&argc, argv);
    auto res = RUN_ALL_TESTS();

    top->final();

    delete top;
    return res;
}
