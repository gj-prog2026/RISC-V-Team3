#include "Vlsu.h"
#include "verilated.h"
#include <cstdio>
#include <cstdint>
#include <cstdlib>

Vlsu *dut;
int fails = 0, tests = 0;

// funct3 values
#define SB 0
#define SH 1
#define SW 2
#define LB 0
#define LH 1
#define LW 2
#define LBU 4
#define LHU 5

void store(int f3, uint32_t addr, uint32_t data, uint32_t exp_be, uint32_t exp_wdata_masked) {
    dut->funct3 = f3;
    dut->ALUResult = addr;
    dut->WriteData = data;
    dut->eval();

    // only care about the bytes that are actually enabled
    uint32_t mask = 0;
    for (int i = 0; i < 4; i++)
        if ((exp_be >> i) & 1) mask |= 0xFF << (i * 8);

    tests++;
    if (dut->ByteEn != exp_be || (dut->StoreData & mask) != exp_wdata_masked) {
        printf("FAIL store f3=%d addr=%08x: byte_en=%x (exp %x) wr_data=%08x (exp %08x)\n",
               f3, addr, dut->ByteEn, exp_be, dut->StoreData & mask, exp_wdata_masked);
        fails++;
    }
}

void load(int f3, uint32_t addr, uint32_t rd_data, uint32_t expected) {
    dut->funct3 = f3;
    dut->ALUResult = addr;
    dut->ReadData = rd_data;
    dut->eval();

    tests++;
    if (dut->LoadData != expected) {
        printf("FAIL load f3=%d addr=%08x rd_data=%08x: got %08x exp %08x\n",
               f3, addr, rd_data, dut->LoadData, expected);
        fails++;
    }
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    dut = new Vlsu;

    // stores
    store(SB, 0x100, 0x12345678, 0b0001, 0x00000078);
    store(SB, 0x101, 0x12345678, 0b0010, 0x00007800);
    store(SB, 0x102, 0x12345678, 0b0100, 0x00780000);
    store(SB, 0x103, 0x12345678, 0b1000, 0x78000000);
    store(SH, 0x100, 0x12345678, 0b0011, 0x00005678);
    store(SH, 0x102, 0x12345678, 0b1100, 0x56780000);
    store(SW, 0x100, 0x12345678, 0b1111, 0x12345678);

    // loads, ReadData = 80 F1 7F 81 (byte 3 .. byte 0)
    uint32_t w = 0x80F17F81;
    load(LB,  0x100, w, 0xFFFFFF81);
    load(LB,  0x101, w, 0x0000007F);
    load(LB,  0x102, w, 0xFFFFFFF1);
    load(LB,  0x103, w, 0xFFFFFF80);
    load(LBU, 0x100, w, 0x00000081);
    load(LBU, 0x101, w, 0x0000007F);
    load(LBU, 0x102, w, 0x000000F1);
    load(LBU, 0x103, w, 0x00000080);
    load(LH,  0x100, w, 0x00007F81);
    load(LH,  0x102, w, 0xFFFF80F1);
    load(LHU, 0x100, w, 0x00007F81);
    load(LHU, 0x102, w, 0x000080F1);
    load(LW,  0x100, w, 0x80F17F81);

    printf("directed tests done: %d fails\n", fails);

    // random loads, compare with a simple C version
    srand(1);
    for (int i = 0; i < 20; i++) {
        uint32_t data = rand() ^ ((uint32_t)rand() << 16);
        uint32_t addr = rand() & ~3;
        int off = rand() % 4;
        int b = (data >> (off * 8)) & 0xFF;
        int h = (data >> ((off & 2) * 8)) & 0xFFFF;   // aligned half
        load(LB,  addr + off, data, (int8_t)b);
        load(LBU, addr + off, data, b);
        load(LH,  addr + (off & 2), data, (int16_t)h);
        load(LHU, addr + (off & 2), data, h);
        load(LW,  addr, data, data);
    }

    printf("%s: %d/%d passed\n", fails ? "LSU FAILED" : "LSU PASSED", tests - fails, tests);
    delete dut;
    return fails ? 1 : 0;
}
