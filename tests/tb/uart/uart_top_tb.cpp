#include <gtest/gtest.h>
#include <cstdint>
#include <memory>
#include "Vuart_top.h"
#include "verilated.h"

// register offsets
enum : uint8_t { RBR = 0, THR = 0, DLL = 0, IER = 1, DLM = 1, IIR = 2,
                 LCR = 3, MCR = 4, LSR = 5, MSR = 6, SCR = 7 };

// LSR bits
enum : uint8_t { LSR_DR = 0x01, LSR_OE = 0x02, LSR_FE = 0x08, LSR_BI = 0x10,
                 LSR_THRE = 0x20, LSR_TEMT = 0x40 };

class UartTopTest : public ::testing::Test {
protected:
    std::unique_ptr<Vuart_top> dut;
    uint64_t cycle = 0;
    int bit_cycles = 27 * 16;   // reset divisor 27, 16 ticks per bit

    void SetUp() override {
        dut = std::make_unique<Vuart_top>();
        dut->clk_i = 0;
        dut->rst_i = 1;
        dut->wr_en_i = 0;
        dut->rd_en_i = 0;
        dut->addr_i = 0;
        dut->wdata_i = 0;
        dut->rx_i = 1;              // idle line
        step();
        step();
        dut->rst_i = 0;
        dut->eval();
        cycle = 0;
    }

    void TearDown() override { dut->final(); }

    void step() {
        dut->clk_i = 0; dut->eval();
        dut->clk_i = 1; dut->eval();
        cycle++;
    }

    void run(uint64_t n) { for (uint64_t i = 0; i < n; i++) step(); }

    // one-cycle bus write (sw to base + off*4)
    void write(uint8_t off, uint8_t data) {
        dut->wr_en_i = 1;
        dut->addr_i = off << 2;
        dut->wdata_i = data;
        step();
        dut->wr_en_i = 0;
        dut->eval();
    }

    // one-cycle bus read (lw from base + off*4); side effects happen at the clock edge
    uint8_t read(uint8_t off) {
        dut->rd_en_i = 1;
        dut->addr_i = off << 2;
        dut->eval();
        uint8_t v = dut->rdata_o & 0xFF;
        step();
        dut->rd_en_i = 0;
        dut->eval();
        return v;
    }

    void set_divisor(uint16_t d) {
        write(LCR, 0x80);
        write(DLL, d & 0xFF);
        write(DLM, d >> 8);
        write(LCR, 0x03);
        bit_cycles = d * 16;
    }

    // poll LSR until a bit in mask is set; returns that LSR value, or -1 on timeout
    int poll_lsr(uint8_t mask, uint64_t max_reads) {
        for (uint64_t i = 0; i < max_reads; i++) {
            uint8_t l = read(LSR);
            if (l & mask) return l;
        }
        return -1;
    }

    // drive rx_i like an external transmitter: start, 8 data bits LSB first, stop
    void drive_bit(int v) { dut->rx_i = v; run(bit_cycles); }
    void drive_frame(uint8_t b, int stop_bit = 1) {
        drive_bit(0);
        for (int i = 0; i < 8; i++) drive_bit((b >> i) & 1);
        drive_bit(stop_bit);
        dut->rx_i = 1;
    }

    // watch tx_o like an external receiver: find the start bit, sample each bit mid-way
    struct Frame { bool ok; uint8_t data; int stop; };
    Frame capture_tx(uint64_t max_wait) {
        Frame f{false, 0, 0};
        uint64_t i = 0;
        while (dut->tx_o == 1) {
            if (i++ >= max_wait) return f;
            step();
        }
        run(bit_cycles / 2);
        if (dut->tx_o != 0) return f;           // start bit must still be low
        for (int b = 0; b < 8; b++) {
            run(bit_cycles);
            f.data |= (dut->tx_o & 1) << b;
        }
        run(bit_cycles);
        f.stop = dut->tx_o;
        f.ok = true;
        return f;
    }
};

// ---------------- reset and bus ----------------

TEST_F(UartTopTest, ResetState) {
    EXPECT_EQ(read(LSR), 0x60);
    EXPECT_EQ(read(IIR), 0x01);
    EXPECT_EQ(read(MSR), 0xB0);
    EXPECT_EQ(read(LCR), 0x00);
    EXPECT_EQ(read(IER), 0x00);
    EXPECT_EQ(dut->tx_o, 1);
    EXPECT_EQ(dut->irq_o, 0);
}

TEST_F(UartTopTest, ReadDataUpperBitsZero) {
    write(SCR, 0xFF);
    dut->rd_en_i = 1;
    dut->addr_i = SCR << 2;
    dut->eval();
    EXPECT_EQ(dut->rdata_o, 0x000000FFu);
    step();
    dut->rd_en_i = 0;
}

// ---------------- TX ----------------

TEST_F(UartTopTest, TxSendsFrame) {
    write(THR, 0x41);
    Frame f = capture_tx(2 * bit_cycles);
    ASSERT_TRUE(f.ok);
    EXPECT_EQ(f.data, 0x41);
    EXPECT_EQ(f.stop, 1);
}

TEST_F(UartTopTest, TxBitTiming) {
    write(THR, 0x01);                  // start bit (0), then d0 = 1: start bit is exactly one bit long
    uint64_t i = 0;
    while (dut->tx_o == 1 && i++ < 2000) step();
    uint64_t fall = cycle;
    while (dut->tx_o == 0 && i++ < 5000) step();
    EXPECT_EQ(cycle - fall, uint64_t(bit_cycles));
}

TEST_F(UartTopTest, ThreBeforeTemt) {
    write(THR, 0x55);
    EXPECT_EQ(read(LSR) & LSR_TEMT, 0);
    int l = poll_lsr(LSR_THRE, 200);   // byte moves into the shift register
    ASSERT_NE(l, -1);
    uint64_t thre_at = cycle;
    EXPECT_EQ(l & LSR_TEMT, 0);        // still sending
    l = poll_lsr(LSR_TEMT, 12 * bit_cycles);
    ASSERT_NE(l, -1);
    EXPECT_GT(cycle - thre_at, uint64_t(9 * bit_cycles));
}

// ---------------- loopback (TX -> RX inside the UART) ----------------

TEST_F(UartTopTest, LoopbackRoundTrip) {
    write(MCR, 0x10);
    for (uint8_t b : {0x41, 0x00, 0xFF, 0x55, 0xA5}) {
        write(THR, b);
        int l = poll_lsr(LSR_DR, 12 * bit_cycles);
        ASSERT_NE(l, -1) << "no byte received for 0x" << std::hex << int(b);
        EXPECT_EQ(l & (LSR_OE | LSR_FE | LSR_BI), 0);
        EXPECT_EQ(read(RBR), b);
        EXPECT_EQ(read(LSR) & LSR_DR, 0);
    }
}

// ---------------- RX from the pin ----------------

TEST_F(UartTopTest, RxReceivesFrame) {
    drive_frame(0xC3);
    uint8_t l = read(LSR);
    EXPECT_EQ(l & LSR_DR, LSR_DR);
    EXPECT_EQ(l & (LSR_OE | LSR_FE | LSR_BI), 0);
    EXPECT_EQ(read(RBR), 0xC3);
    EXPECT_EQ(read(LSR) & LSR_DR, 0);
}

TEST_F(UartTopTest, RxIgnoresGlitch) {
    dut->rx_i = 0;
    run(50);                            // far shorter than half a bit
    dut->rx_i = 1;
    run(12 * bit_cycles);
    EXPECT_EQ(read(LSR) & LSR_DR, 0);
    drive_frame(0x3C);                  // still receives normally afterwards
    EXPECT_EQ(read(RBR), 0x3C);
}

// After a bad stop bit the receiver re-synchronises on the low level and starts
// another (garbage) frame; these tests read straight away, before that one finishes.
TEST_F(UartTopTest, RxFramingError) {
    drive_frame(0x5A, 0);
    uint8_t l = read(LSR);
    EXPECT_EQ(l & (LSR_DR | LSR_FE), LSR_DR | LSR_FE);
    EXPECT_EQ(l & LSR_BI, 0);
    EXPECT_EQ(read(RBR), 0x5A);
    EXPECT_EQ(read(LSR) & LSR_FE, 0);   // cleared by the previous LSR read
}

TEST_F(UartTopTest, RxBreak) {
    drive_frame(0x00, 0);               // line low for a whole frame
    uint8_t l = read(LSR);
    EXPECT_EQ(l & (LSR_BI | LSR_FE | LSR_DR), LSR_BI | LSR_FE | LSR_DR);
    EXPECT_EQ(read(RBR), 0x00);
}

TEST_F(UartTopTest, RxOverrunKeepsOldByte) {
    drive_frame(0x11);
    drive_frame(0x22);                  // first byte never read
    uint8_t l = read(LSR);
    EXPECT_EQ(l & (LSR_OE | LSR_DR), LSR_OE | LSR_DR);
    EXPECT_EQ(read(RBR), 0x11);
    EXPECT_EQ(read(LSR) & (LSR_OE | LSR_DR), 0);
}

// ---------------- interrupts ----------------

TEST_F(UartTopTest, IrqRxData) {
    write(IER, 0x01);
    EXPECT_EQ(dut->irq_o, 0);
    drive_frame(0x7E);
    EXPECT_EQ(dut->irq_o, 1);
    EXPECT_EQ(read(IIR), 0x04);
    EXPECT_EQ(read(RBR), 0x7E);
    EXPECT_EQ(dut->irq_o, 0);
    EXPECT_EQ(read(IIR), 0x01);
}

TEST_F(UartTopTest, IrqThre) {
    write(IER, 0x02);                   // enabled while THR is already empty
    run(3);
    EXPECT_EQ(dut->irq_o, 1);
    EXPECT_EQ(read(IIR), 0x02);         // this read acknowledges it
    EXPECT_EQ(dut->irq_o, 0);
    EXPECT_EQ(read(IIR), 0x01);

    write(THR, 0x41);                   // THR fills, then empties when the frame starts
    uint64_t i = 0;
    while (!dut->irq_o && i++ < 200) step();
    EXPECT_EQ(dut->irq_o, 1);
    EXPECT_EQ(read(IIR), 0x02);
}

TEST_F(UartTopTest, IrqPriority) {
    write(IER, 0x07);
    run(3);
    EXPECT_EQ(read(IIR), 0x02);         // only "THR empty" so far; read acknowledges it
    drive_frame(0x5A, 0);               // byte with a framing error
    EXPECT_EQ(read(IIR), 0x06);         // line status first
    read(LSR);                          // clears FE
    EXPECT_EQ(read(IIR), 0x04);         // then received data
    read(RBR);
    EXPECT_EQ(read(IIR), 0x01);         // nothing left
    EXPECT_EQ(dut->irq_o, 0);
}

// ---------------- baud rate change ----------------

// Shrinking the divisor can leave the baud counter past the new end value,
// so the first tick can take up to 65536 cycles (the edge case in uart_baud).
TEST_F(UartTopTest, NewDivisor) {
    set_divisor(13);
    EXPECT_EQ(read(LCR), 0x03);
    write(THR, 0x01);
    uint64_t i = 0;
    while (dut->tx_o == 1 && i++ < 70000) step();
    ASSERT_EQ(dut->tx_o, 0) << "no start bit";
    uint64_t fall = cycle;
    while (dut->tx_o == 0 && i++ < 80000) step();
    EXPECT_EQ(cycle - fall, uint64_t(13 * 16));

    ASSERT_NE(poll_lsr(LSR_TEMT, 12 * bit_cycles), -1);  // wait until the 0x01 frame has fully left
    write(MCR, 0x10);                                    // now switch to loopback
    write(THR, 0x99);
    int l = poll_lsr(LSR_DR, 12 * bit_cycles);
    ASSERT_NE(l, -1);
    EXPECT_EQ(read(RBR), 0x99);
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    ::testing::InitGoogleTest(&argc, argv);
    return RUN_ALL_TESTS();
}