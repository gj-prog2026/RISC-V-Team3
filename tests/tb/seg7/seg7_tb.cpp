#include "Vseg7.h"
#include "verilated.h"
#include <cstdio>
#include <cstdint>

Vseg7 *top;
int fails = 0;
int checks = 0;

enum { VALUE = 0x0, BAD = 0x4 };
enum { BYTE = 0, HALF = 1, WORD = 2 };

//expected pins for 0-f, active-low, dot off
const uint8_t PAT[16] = { 0xc0, 0xf9, 0xa4, 0xb0, 0x99, 0x92, 0x82, 0xf8,
                          0x80, 0x90, 0x88, 0x83, 0xc6, 0xa1, 0x86, 0x8e };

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

// display
int hex(int i) {
    switch (i) {
        case 0: return top->hex0;
        case 1: return top->hex1;
        case 2: return top->hex2;
        case 3: return top->hex3;
        case 4: return top->hex4;
        default: return top->hex5;
    }
}

// 1 if all six displays show the digits of v
int shows(uint32_t v) {
    for (int i = 0; i < 6; i++)
        if (hex(i) != PAT[(v >> 4*i) & 0xf]) return 0;
    return 1;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    top = new Vseg7;

    //resets
    reset();
    check("reset value 0", read(VALUE), 0);
    check("reset shows 0", shows(0), 1);

    //write goes to the displays and reads back
    check("write ok", write(VALUE, 0x123456), 0);
    check("readback", read(VALUE), 0x123456);
    check("hex0 is 6", top->hex0, PAT[6]);
    check("hex5 is 1", top->hex5, PAT[1]);
    check("shows 123456", shows(0x123456), 1);

    //only 24 bits kept
    write(VALUE, 0xffffffff);
    check("24 bits", read(VALUE), 0xffffff);
    check("shows ffffff", shows(0xffffff), 1);

    //every digit 0-f on hex0
    int bad = 0;
    for (int d = 0; d < 16; d++) {
        write(VALUE, d);
        if (top->hex0 != PAT[d]) bad++;
    }
    check("digits 0-f", bad, 0);

    //stay off
    write(VALUE, 0x888888);
    check("dots off", (top->hex0 & top->hex1 & top->hex2 & top->hex3 & top->hex4 & top->hex5) >> 7, 1);

    //same cycle as valid
    top->mmio_valid = 1; top->mmio_we = 0; top->mmio_size = WORD; top->mmio_addr = VALUE; top->eval();
    check("ready with valid", top->mmio_ready, 1);
    top->mmio_valid = 0; top->eval();
    check("no ready idle", top->mmio_ready, 0);

    //errors
    write(VALUE, 0xabcdef);
    check("write 0x4 err", write(BAD, 0x111111), 1);
    check("byte write err", write(VALUE, 0x111111, BYTE), 1);
    check("value unchanged", read(VALUE), 0xabcdef);
    check("read 0x4 err", read_err(BAD), 1);
    check("half read err", read_err(VALUE, HALF), 1);
    check("half read data 0", read(VALUE, HALF), 0);
    check("word read no err", read_err(VALUE), 0);

    //reset clears
    reset();
    check("reset clears", read(VALUE), 0);

    printf("%d checks\n", checks);
    if (fails) printf("SEG7 TB: %d FAILED\n", fails); else printf("SEG7 TB: ALL PASSED\n");
    delete top;
    return fails ? 1 : 0;
}
