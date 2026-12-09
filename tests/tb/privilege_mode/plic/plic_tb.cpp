#include "Vplic.h"
#include "tb_common.h"

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Testbench<Vplic> tb("plic");
    auto& top = tb.top;
    const uint32_t PRIORITY = 4, PENDING = 0x1000;
    const uint32_t ENABLE_M = 0x2000, ENABLE_S = 0x2080;
    const uint32_t THRESHOLD_M = 0x200000, CLAIM_M = 0x200004;
    const uint32_t THRESHOLD_S = 0x201000, CLAIM_S = 0x201004;
    const uint32_t uart_id = 1, uart_bit = 1u << uart_id;

    auto write = [&](uint32_t addr, uint32_t data) {
        top.addr_i = addr;
        top.wdata_i = data;
        top.wr_en_i = 1;
        top.rd_en_i = 0;
        tb.tick(top.clk_i);
        top.wr_en_i = 0;
    };
    auto read = [&](uint32_t addr, uint32_t expected) {
        top.addr_i = addr;
        top.rd_en_i = 1;
        top.clk_i = 0;
        tb.eval();
        tb.check(top.rdata_o, expected, "MMIO read before claim side effects");
        top.clk_i = 1;
        tb.eval();
        top.rd_en_i = 0;
    };
    auto irq = [&](bool machine, bool supervisor) {
        tb.check(top.meip_o, machine, "meip_o");
        tb.check(top.seip_o, supervisor, "seip_o");
    };

    top.rst_i = 1;
    top.uart_irq_i = 0;
    write(PRIORITY, 7);
    top.rst_i = 0;
    read(PRIORITY, 0);
    read(ENABLE_M, 0);
    read(ENABLE_S, 0);
    read(0xFFFF, 0);
    irq(0, 0);

    // A pulse is latched even if the source is disabled at the time.
    top.uart_irq_i = 1;
    tb.tick(top.clk_i);
    top.uart_irq_i = 0;
    read(PENDING, uart_bit);
    read(CLAIM_M, 0);
    write(ENABLE_M, 0xFFFFFFFF);
    read(ENABLE_M, uart_bit);
    read(CLAIM_M, 0); // Priority zero
    write(PRIORITY, 0xBB);
    read(PRIORITY, 3);
    irq(1, 0);
    write(ENABLE_S, uart_bit);
    irq(1, 1);
    write(THRESHOLD_M, 3);
    irq(0, 1);
    write(THRESHOLD_S, 4);
    irq(0, 0);
    read(THRESHOLD_M, 3);
    read(THRESHOLD_S, 4);

    // Thresholds suppress notification, but an enabled context can still claim.
    read(CLAIM_M, uart_id);
    read(PENDING, 0);
    read(CLAIM_S, 0);
    top.uart_irq_i = 1;
    write(CLAIM_M, 2); // Wrong source ID
    read(PENDING, 0);
    write(ENABLE_M, 0);
    write(CLAIM_M, uart_id); // Disabled context
    read(PENDING, 0);
    write(ENABLE_M, uart_bit);
    write(CLAIM_M, uart_id); // The source is still high, so it becomes pending again
    read(PENDING, uart_bit);
    write(THRESHOLD_S, 2);
    irq(0, 1);
    top.uart_irq_i = 0;
    read(CLAIM_S, uart_id);
    irq(0, 0);
    write(CLAIM_S, uart_id);
    read(PENDING, 0);

    top.uart_irq_i = 1;
    tb.tick(top.clk_i);
    irq(0, 1);
    top.rst_i = 1;
    tb.tick(top.clk_i);
    irq(0, 0);
    tb.check(top.rdata_o, 0, "reset pending state");
    return tb.finish();
}
