# test program for fpga/programs/uart_loader.s, sent by tests/tb/uart_loader_tb.cpp to KERNEL_LOAD
# checks a0 = 0, a1 = DTB_LOAD with a dtb there, and the byte sum of the block
# loaded at SBI_LOAD (length and sum at PARAMS, also sent by the testbench), then a0 = 0x600D

.include "memmap.inc"
.equ PARAMS, 0x80300000

.text
.globl main
main:
    bnez    a0, bad1            # hart 0
    li      t0, DTB_LOAD
    bne     a1, t0, bad2
    lw      t1, 0(a1)
    li      t0, FDT_MAGIC_LE
    bne     t1, t0, bad3
    li      t0, PARAMS
    lw      t1, 0(t0)           # length
    lw      t2, 4(t0)           # expected sum
    li      t3, SBI_LOAD
    li      t4, 0
sum:
    beqz    t1, check
    lbu     t5, 0(t3)
    add     t4, t4, t5
    addi    t3, t3, 1
    addi    t1, t1, -1
    j       sum
check:
    bne     t4, t2, bad4
    li      a0, 0x600D
done:
    j       done
bad1:
    li      a0, 0xBAD1
    j       done
bad2:
    li      a0, 0xBAD2
    j       done
bad3:
    li      a0, 0xBAD3
    j       done
bad4:
    li      a0, 0xBAD4
    j       done
