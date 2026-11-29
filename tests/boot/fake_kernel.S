# fake kernel at KERNEL_LOAD
# checks the dtb, sums 5+4+3+2+1 using the stack, then a0 = 0xB007

.include "memmap.inc"
.text
.globl main
main:
    lw      t1, 0(a1)
    li      t0, FDT_MAGIC_LE
    bne     t1, t0, bad
    li      s0, 0
    li      s1, 5
loop:
    addi    sp, sp, -4          # push s1
    sw      s1, 0(sp)
    jal     ra, add_top
    addi    s1, s1, -1
    bne     s1, zero, loop
    li      t0, 15
    bne     s0, t0, bad
    li      a0, 0xB007          # expected = 0xB007
_wait:
    j       _wait
add_top:                        # pop and add to s0
    lw      t0, 0(sp)
    addi    sp, sp, 4
    add     s0, s0, t0
    ret
bad:
    li      a0, 0xBAD4
    j       bad
