#include "Vpwm.h"
#include "verilated.h"
#include <gtest/gtest.h>
#include <cstdint>

enum { PERIOD = 0x0, DUTY = 0x4, ENABLE = 0x8, BAD = 0xc };
enum { BYTE = 0, HALF = 1, WORD = 2 };

class PwmTest : public ::testing::Test {
protected:
    Vpwm *top;

    void SetUp() override {
        top = new Vpwm;
        top->clk = 0; top->mmio_valid = 0; top->mmio_we = 0;
        top->mmio_size = WORD; top->mmio_addr = 0; top->mmio_wdata = 0;
        reset();
    }
    void TearDown() override { top->final(); delete top; }

    void tick() {
        top->clk = 0; top->eval();
        top->clk = 1; top->eval();
    }
    void reset() {
        top->mmio_valid = 0; top->rst = 1; tick(); top->rst = 0; tick();
    }

    // drive one access for a cycle, return mmio_error
    int access(bool we, uint32_t a, uint32_t v, int size) {
        top->mmio_valid = 1; top->mmio_we = we; top->mmio_size = size;
        top->mmio_addr = a; top->mmio_wdata = v; top->eval();
        int err = top->mmio_error;
        if (we) tick();
        top->mmio_valid = 0; top->eval();
        return err;
    }
    int write(uint32_t a, uint32_t v, int size = WORD) { return access(1, a, v, size); }
    int read_err(uint32_t a, int size = WORD)          { return access(0, a, 0, size); }
    uint32_t read(uint32_t a, int size = WORD) {
        top->mmio_valid = 1; top->mmio_we = 0; top->mmio_size = size;
        top->mmio_addr = a; top->eval();
        uint32_t d = top->mmio_rdata;
        top->mmio_valid = 0; top->eval();
        return d;
    }

    // run n cycles, return how many had pwm_out high
    int count_high(int n) {
        int h = 0;
        for (int i = 0; i < n; i++) { h += top->pwm_out; tick(); }
        return h;
    }
    // run n cycles (n <= 32), bit i = pwm_out in cycle i
    uint32_t pattern(int n) {
        uint32_t p = 0;
        for (int i = 0; i < n; i++) { p |= (uint32_t)top->pwm_out << i; tick(); }
        return p;
    }
    // disable then enable: counter restarts at 0, next cycle starts a full period
    void restart() { write(ENABLE, 0); write(ENABLE, 1); }
    // small period so tests are short: 10 cycles, 3 high
    void small_setup() { write(PERIOD, 10); write(DUTY, 3); restart(); }
};

// reset values: 20 ms period, 1.5 ms duty at 12.5 MHz, disabled, output low
TEST_F(PwmTest, ResetDefaults) {
    EXPECT_EQ(read(PERIOD), 250000u);
    EXPECT_EQ(read(DUTY), 18750u);
    EXPECT_EQ(read(ENABLE), 0u);
    EXPECT_EQ(count_high(20), 0);
}

// registers write and read back, writes report no error
TEST_F(PwmTest, WriteReadBack) {
    EXPECT_EQ(write(PERIOD, 10), 0);
    EXPECT_EQ(write(DUTY, 3), 0);
    EXPECT_EQ(write(ENABLE, 1), 0);
    EXPECT_EQ(read(PERIOD), 10u);
    EXPECT_EQ(read(DUTY), 3u);
    EXPECT_EQ(read(ENABLE), 1u);
}

// enabling starts a full period: high for cycles 0..2, low for 3..9
TEST_F(PwmTest, WaveformShape) {
    small_setup();
    EXPECT_EQ(pattern(10), 0b0000000111u);
}

// 3 periods of 10 cycles with duty 3 = 9 high cycles
TEST_F(PwmTest, SeveralPeriods) {
    small_setup();
    EXPECT_EQ(count_high(30), 9);
}

TEST_F(PwmTest, DutyZeroNeverHigh) {
    write(PERIOD, 10); write(DUTY, 0); restart();
    EXPECT_EQ(count_high(20), 0);
}

TEST_F(PwmTest, DutyEqualPeriodAlwaysHigh) {
    write(PERIOD, 10); write(DUTY, 10); restart();
    EXPECT_EQ(count_high(20), 20);
}

TEST_F(PwmTest, DutyAbovePeriodAlwaysHigh) {
    write(PERIOD, 10); write(DUTY, 50); restart();
    EXPECT_EQ(count_high(20), 20);
}

// disabled holds the output low
TEST_F(PwmTest, DisableHoldsLow) {
    small_setup();
    write(ENABLE, 0);
    EXPECT_EQ(count_high(20), 0);
}

// shrinking the period while the counter is past the new end wraps at once (>=, not ==)
TEST_F(PwmTest, ShrinkPeriodWraps) {
    write(PERIOD, 100); write(DUTY, 50); restart();
    count_high(60);                 // counter now past 10
    write(PERIOD, 10);              // counter keeps counting this cycle
    write(DUTY, 3);                 // counter >= period-1 here, wraps to 0
    EXPECT_EQ(count_high(10), 3);
}

// enable only uses bit 0
TEST_F(PwmTest, EnableBit0Only) {
    write(ENABLE, 0xfffffffe);
    EXPECT_EQ(read(ENABLE), 0u);
}

// ready in the same cycle as valid, not when idle
TEST_F(PwmTest, ReadyWithValid) {
    top->mmio_valid = 1; top->mmio_we = 0; top->mmio_size = WORD; top->mmio_addr = DUTY; top->eval();
    EXPECT_EQ(top->mmio_ready, 1);
    top->mmio_valid = 0; top->eval();
    EXPECT_EQ(top->mmio_ready, 0);
}

// word access only, offset 0xc doesn't exist, bad writes change nothing
TEST_F(PwmTest, BadAccesses) {
    write(DUTY, 3);
    EXPECT_EQ(write(DUTY, 5, BYTE), 1);
    EXPECT_EQ(write(DUTY, 5, HALF), 1);
    EXPECT_EQ(read(DUTY), 3u);
    EXPECT_EQ(write(BAD, 1), 1);
    EXPECT_EQ(read_err(BAD), 1);
    EXPECT_EQ(read_err(PERIOD, HALF), 1);
    EXPECT_EQ(read(PERIOD, HALF), 0u);
    EXPECT_EQ(read_err(PERIOD), 0);
}

// reset puts the defaults back and stops the output
TEST_F(PwmTest, ResetAgain) {
    small_setup();
    reset();
    EXPECT_EQ(read(PERIOD), 250000u);
    EXPECT_EQ(read(DUTY), 18750u);
    EXPECT_EQ(read(ENABLE), 0u);
    EXPECT_EQ(count_high(20), 0);
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    ::testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}