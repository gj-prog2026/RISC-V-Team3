#include "Vgpio.h"
#include "verilated.h"
#include <cstdio>
#include <cstdint>

Vgpio *top;
int fails = 0;
int checks = 0;

enum { LED = 0x0, SW = 0x4, KEY = 0x8, BAD = 0xc };
enum { BYTE = 0, HALF = 1, WORD = 2 };

void tick() {
    top->clk = 0; top->eval();
    top->clk = 1; top->eval();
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

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    top = new Vgpio;

    //reset and leds off
    top->sw = 0; top->key = 0b11;                          //not pressed
    reset();
    check("reset leds off", top->ledr, 0);

    //write goes to the pins and reads back, 10 bits kept
    check("led write ok", write(LED, 0x2a5), 0);
    check("led pins", top->ledr, 0x2a5);
    check("led readback", read(LED), 0x2a5);
    write(LED, 0xffffffff);
    check("led 10 bits", read(LED), 0x3ff);

    //switches so new value shows after 2 clocks
    top->sw = 0x155; tick();
    check("sw after 1 clk", read(SW), 0);
    tick();
    check("sw after 2 clk", read(SW), 0x155);

    //active-low pins, read as pressed = 1
    top->key = 0b10; tick(); tick();
    check("key0 pressed", read(KEY), 0b01);
    top->key = 0b00; tick(); tick();
    check("both pressed", read(KEY), 0b11);

    //same cycle as valid
    top->mmio_valid = 1; top->mmio_we = 0; top->mmio_size = WORD; top->mmio_addr = LED; top->eval();
    check("ready with valid", top->mmio_ready, 1);
    top->mmio_valid = 0; top->eval();
    check("no ready idle", top->mmio_ready, 0);

    //errors
    write(LED, 0x0f0);
    check("write sw err", write(SW, 0x3ff), 1);
    check("write key err", write(KEY, 0x3), 1);
    check("byte write err", write(LED, 0x3ff, BYTE), 1);
    check("leds unchanged", top->ledr, 0x0f0);
    check("read 0xc err", read_err(BAD), 1);
    check("half read err", read_err(SW, HALF), 1);
    check("half read data 0", read(SW, HALF), 0);
    check("word read no err", read_err(SW), 0);

    //reset clears the leds again
    reset();
    check("reset clears", top->ledr, 0);

    printf("%d checks\n", checks);
    if (fails) printf("GPIO TB: %d FAILED\n", fails); else printf("GPIO TB: ALL PASSED\n");
    delete top;
    return fails ? 1 : 0;
}
