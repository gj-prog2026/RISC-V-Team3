#include "Vfp_regfile.h"
#include "gtest/gtest.h"
#include "verilated.h"

#include <cstdint>
#include <random>

Vfp_regfile* top;

class TestFpRegfile : public ::testing::Test {
public:
    void SetUp() override {
        top->clk   = 0;
        top->WEN4  = 0;
        top->addr1 = 0; top->addr2 = 0; top->addr3 = 0; top->addr4 = 0;
        top->WD4   = 0;
        top->eval();
    }

    // one full clock cycle: rising edge, then falling edge (the write happens on the falling edge)
    void cycle() {
        top->clk = 1; top->eval();
        top->clk = 0; top->eval();
    }

    void write(uint8_t addr, uint32_t data) {
        top->addr4 = addr;
        top->WD4   = data;
        top->WEN4  = 1;
        cycle();
        top->WEN4  = 0;
        top->eval();
    }

    void read3(uint8_t a1, uint8_t a2, uint8_t a3) {
        top->addr1 = a1; top->addr2 = a2; top->addr3 = a3;
        top->eval();
    }
};

// ---------------- f0 is a normal register (unlike x0) ----------------
TEST_F(TestFpRegfile, F0IsWritable) {
    write(0, 0xDEADBEEF);
    read3(0, 0, 0);
    EXPECT_EQ(top->RD1, 0xDEADBEEFu) << "f0 must not be hardwired to zero";
    EXPECT_EQ(top->RD2, 0xDEADBEEFu);
    EXPECT_EQ(top->RD3, 0xDEADBEEFu);
}

// ---------------- every register, every read port ----------------
TEST_F(TestFpRegfile, WriteAllReadBackAllPorts) {
    for (int r = 0; r < 32; r++) write(r, 0x3F800000u + r);   // distinct value per register

    for (int r = 0; r < 32; r++) {
        read3(r, r, r);
        EXPECT_EQ(top->RD1, 0x3F800000u + r) << "RD1, f" << r;
        EXPECT_EQ(top->RD2, 0x3F800000u + r) << "RD2, f" << r;
        EXPECT_EQ(top->RD3, 0x3F800000u + r) << "RD3, f" << r;
    }
}

// ---------------- three ports read different registers at once (fmadd rs1, rs2, rs3) ----------------
TEST_F(TestFpRegfile, ThreeIndependentReads) {
    write(1, 0x11111111);
    write(2, 0x22222222);
    write(3, 0x33333333);
    read3(1, 2, 3);
    EXPECT_EQ(top->RD1, 0x11111111u);
    EXPECT_EQ(top->RD2, 0x22222222u);
    EXPECT_EQ(top->RD3, 0x33333333u);

    read3(3, 1, 2);                                            // rotate: ports aren't tied to addresses
    EXPECT_EQ(top->RD1, 0x33333333u);
    EXPECT_EQ(top->RD2, 0x11111111u);
    EXPECT_EQ(top->RD3, 0x22222222u);
}

// ---------------- write enable ----------------
TEST_F(TestFpRegfile, NoWriteWhenDisabled) {
    write(7, 0xAAAAAAAA);
    top->addr4 = 7; top->WD4 = 0x55555555; top->WEN4 = 0;
    cycle();
    read3(7, 7, 7);
    EXPECT_EQ(top->RD1, 0xAAAAAAAAu) << "register changed with WEN4 = 0";
}

TEST_F(TestFpRegfile, WriteOnlyTargetsAddr4) {
    write(4, 0x44444444);
    write(5, 0x55555555);
    write(4, 0xCAFEF00D);                                      // overwrite f4 only
    read3(4, 5, 4);
    EXPECT_EQ(top->RD1, 0xCAFEF00Du);
    EXPECT_EQ(top->RD2, 0x55555555u) << "neighbouring register was disturbed";
}

// ---------------- negedge write: decode sees writeback in the same cycle ----------------
TEST_F(TestFpRegfile, WriteVisibleInSameCycle) {
    write(9, 0x00000001);                                      // old value
    top->addr1 = 9;                                            // decode reads f9...
    top->addr4 = 9; top->WD4 = 0x0BADCAFE; top->WEN4 = 1;     // ...while writeback writes it

    top->clk = 1; top->eval();                                 // rising edge: nothing written yet
    EXPECT_EQ(top->RD1, 0x00000001u) << "write happened on the rising edge";

    top->clk = 0; top->eval();                                 // falling edge, same cycle
    EXPECT_EQ(top->RD1, 0x0BADCAFEu) << "new value must be readable before the next rising edge";
    top->WEN4 = 0;
}

// ---------------- debug output ----------------
TEST_F(TestFpRegfile, Fa0TracksF10) {
    write(10, 0x40490FDB);                                     // pi
    EXPECT_EQ(top->fa0, 0x40490FDBu);
    write(11, 0x12345678);                                     // a different register must not affect it
    EXPECT_EQ(top->fa0, 0x40490FDBu);
}

// ---------------- random vs C++ model ----------------
TEST_F(TestFpRegfile, RandomAgainstModel) {
    std::mt19937 rng(7);
    uint32_t model[32];
    for (int r = 0; r < 32; r++) { model[r] = rng(); write(r, model[r]); }   // known starting state

    for (int i = 0; i < 5000; i++) {
        uint8_t a1 = rng() % 32, a2 = rng() % 32, a3 = rng() % 32;
        read3(a1, a2, a3);
        ASSERT_EQ(top->RD1, model[a1]) << "iter " << i;
        ASSERT_EQ(top->RD2, model[a2]) << "iter " << i;
        ASSERT_EQ(top->RD3, model[a3]) << "iter " << i;
        EXPECT_EQ(top->fa0, model[10]);

        if (rng() & 1) {                                       // random write (or a disabled one)
            uint8_t wa = rng() % 32; uint32_t wd = rng(); bool en = rng() & 1;
            top->addr4 = wa; top->WD4 = wd; top->WEN4 = en;
            cycle();
            top->WEN4 = 0;
            if (en) model[wa] = wd;
        }
    }
}

int main(int argc, char **argv) {
    top = new Vfp_regfile;
    testing::InitGoogleTest(&argc, argv);
    int res = RUN_ALL_TESTS();
    top->final();
    delete top;
    return res;
}