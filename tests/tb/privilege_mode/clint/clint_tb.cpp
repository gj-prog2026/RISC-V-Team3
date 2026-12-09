#include "Vclient.h"  // clint.sv declares module client
#include "tb_common.h"

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Testbench<Vclient> tb("clint");
    auto& top = tb.top;
    const uint32_t MSIP = 0x02000000;
    const uint32_t CMP_LO = 0x02004000, CMP_HI = 0x02004004;
    const uint32_t TIME_LO = 0x0200BFF8, TIME_HI = 0x0200BFFC;

    // Sample the response before the rising edge that accepts the transaction.
    auto request = [&](bool valid, bool write, uint32_t addr, uint32_t data,
                       int size, bool error, uint32_t response) {
        top.clk = 0;
        top.MMIO_valid = valid;
        top.MMIO_we = write;
        top.MMIO_addr = addr;
        top.MMIO_wdata = data;
        top.MMIO_size = size;
        tb.eval();
        tb.check(top.MMIO_ready, valid, "MMIO_ready");
        tb.check(top.MMIO_error, error, "MMIO_error");
        tb.check(top.MMIO_rdata, response, "MMIO_rdata");
        top.clk = 1;
        tb.eval();
    };
    auto write = [&](uint32_t addr, uint32_t data) {
        request(1, 1, addr, data, 2, false, 0);
    };
    auto read = [&](uint32_t addr, uint32_t expected) {
        request(1, 0, addr, 0, 2, false, expected);
    };
    auto idle = [&]() { request(0, 0, 0, 0, 0, false, 0); };

    top.rst = 1;
    write(MSIP, 1);
    tb.check(top.mtime, 0, "reset mtime");
    tb.check(top.MSIP, 0, "reset MSIP");
    tb.check(top.MTIP, 0, "reset MTIP");
    top.rst = 0;
    read(CMP_LO, 0xFFFFFFFF);
    read(CMP_HI, 0xFFFFFFFF);
    idle();
    tb.check(top.mtime, 3, "mtime increments on reads and idle cycles");

    write(MSIP, 0xFFFFFFFF);
    tb.check(top.MSIP, 1, "set MSIP");
    read(MSIP, 1);
    request(0, 1, MSIP, 0, 2, false, 0);
    for (int size : {0, 1, 3})
        request(1, 1, MSIP, 0, size, true, 0);
    request(1, 0, MSIP + 4, 0, 2, true, 0);
    request(1, 1, MSIP + 1, 0, 2, true, 0);
    read(MSIP, 1);
    write(MSIP, 2);
    tb.check(top.MSIP, 0, "only bit 0 controls MSIP");

    // Check the exact compare boundary and both halves of the 64-bit counter.
    write(CMP_LO, 100);
    write(CMP_HI, 0);
    write(TIME_LO, 99);
    tb.check(top.mtime, 99, "write overrides increment");
    tb.check(top.MTIP, 0, "before compare");
    idle();
    tb.check(top.MTIP, 1, "at compare");
    read(TIME_LO, 100);
    tb.check(top.MTIP, 1, "after compare");
    write(CMP_HI, 1);
    tb.check(top.MTIP, 0, "later deadline");
    write(TIME_LO, 0xFFFFFFFF);
    idle();
    tb.check(top.mtime, 0x100000000ULL, "carry into mtime high word");
    read(TIME_HI, 1);
    write(TIME_HI, 2);
    tb.check(top.mtime, 0x200000001ULL, "preserve low word");
    tb.check(top.MTIP, 1, "high word comparison");
    read(CMP_HI, 1);
    read(CMP_LO, 100);
    top.rst = 1;
    idle();
    tb.check(top.MTIP, 0, "reset clears timer interrupt");
    return tb.finish();
}
