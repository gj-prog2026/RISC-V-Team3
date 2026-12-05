#include "Vspi_master.h"
#include "verilated.h"
#include <cstdio>
#include <cstdint>

Vspi_master *top;
int fails = 0;
int checks = 0;

enum { TX = 0x0, RX = 0x4, STATUS = 0x8, CS = 0xc };

//records the byte it gets
uint8_t got = 0, reply = 0xe5;
int pulses = 0, sclk_prev = 1;

void slave() {
    if (sclk_prev && !top->spi_sclk) {                     // falling
        top->spi_miso = reply >> 7; reply <<= 1;
    }
    if (!sclk_prev && top->spi_sclk) {                     // rising
        got = (got << 1) | top->spi_mosi; pulses++;
    }
    sclk_prev = top->spi_sclk;
}

void tick() {
    top->clk = 0; top->eval();
    top->clk = 1; top->eval();
    slave(); top->eval();
}

void reset() {
    top->mmio_valid = 0; top->rst = 1; tick(); top->rst = 0; tick();
}

void check(const char *name, int got, int exp) {
    checks++;
    if (got == exp) printf("%-18s PASS\n", name);
    else { printf("%-18s FAIL: got 0x%x expected 0x%x\n", name, got, exp); fails++; }
}

// drive one access for a cycle, return mmio_error
int access(bool we, uint32_t a, uint32_t v, int size = 2) {
    top->mmio_valid = 1; top->mmio_we = we; top->mmio_size = size;
    top->mmio_addr = a; top->mmio_wdata = v; top->eval();
    int err = top->mmio_error;
    if (we) tick();
    top->mmio_valid = 0; top->eval();
    return err;
}
uint32_t read(uint32_t a) {
    top->mmio_valid = 1; top->mmio_we = 0; top->mmio_size = 2;
    top->mmio_addr = a; top->eval();
    uint32_t d = top->mmio_rdata;
    top->mmio_valid = 0; top->eval();
    return d;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    top = new Vspi_master;

    //reset
    reset();
    check("reset not busy", read(STATUS), 0);
    check("reset cs_n high", top->spi_cs_n, 1);
    check("reset sclk high", top->spi_sclk, 1);

    //cs register drives the pin
    access(1, CS, 1);
    check("cs_n low", top->spi_cs_n, 0);

    //send 0x80 (read devid), get 0xe5 back
    access(1, TX, 0x80);
    check("busy after write", read(STATUS), 1);
    check("tx busy err", access(1, TX, 0x55), 1);
    for (int i = 0; read(STATUS) && i < 1000; i++) tick();   // wait, give up if stuck
    check("8 sclk pulses", pulses, 8);
    check("slave got 0x80", got, 0x80);
    check("rx is 0xe5", read(RX), 0xe5);
    check("sclk idle high", top->spi_sclk, 1);

    //errors
    check("read tx err", access(0, TX, 0), 1);
    check("write rx err", access(1, RX, 0), 1);
    check("byte write err", access(1, CS, 0, 0), 1);

    printf("%d checks\n", checks);
    if (fails) printf("SPI TB: %d FAILED\n", fails); else printf("SPI TB: ALL PASSED\n");
    delete top;
    return fails ? 1 : 0;
}
