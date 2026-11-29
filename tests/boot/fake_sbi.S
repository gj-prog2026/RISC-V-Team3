# fake opensbi at SBI_LOAD
# checks a0 = 0 and a1 = dtb, then jumps to the kernel with the same a0/a1

.include "memmap.inc"
.text
.globl main
main:
    bne     a0, zero, bad       # hart 0
    li      t0, DTB_LOAD
    bne     a1, t0, bad
    lw      t1, 0(a1)           # dtb magic
    li      t0, FDT_MAGIC_LE
    bne     t1, t0, bad
    li      sp, STACK_TOP
    li      t0, KERNEL_LOAD
    jalr    zero, 0(t0)
bad:
    li      a0, 0xBAD3
    j       bad
