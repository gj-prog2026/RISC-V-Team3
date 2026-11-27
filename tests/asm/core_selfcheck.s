# Self-checking test for the pipelined core (forwarding, load-use, flush, all load/store sizes, jal/jalr)
# Must fit in the 512-byte instruction ROM (128 instructions).
# Self-checking program. a0 = 0x600D at the end = all pass, otherwise a0 = id of the first failing test.
.macro CHK reg, val, id
    li   t6, \val
    li   a0, \id
    bne  \reg, t6, fail
.endm
.text
.globl main
main:
# 1-3 forwarding: M->E, W->E, both
    addi x1, x0, 5
    addi x2, x1, 7          # x1 from M
    add  x3, x1, x2         # x1 from W, x2 from M
    CHK x2, 12, 1
    CHK x3, 17, 2
# 3 forwarding priority: newest wins
    addi x4, x0, 1
    addi x4, x0, 2
    add  x5, x4, x0
    CHK x5, 2, 3
# 4 x0 never forwarded
    addi x0, x0, 9
    add  x6, x0, x0
    CHK x6, 0, 4
# 5 ALU ops
    li   x7, -8
    srai x8, x7, 1
    CHK x8, -4, 5
    slt  x8, x7, x1
    CHK x8, 1, 7
    sltu x8, x7, x1
    CHK x8, 0, 8
    sub  x8, x1, x7
    CHK x8, 13, 9
# 11 lui / auipc
    lui  x9, 0x12345
    CHK x9, 0x12345000, 11
    auipc x9, 0
    auipc x11, 0
    sub  x9, x11, x9
    CHK x9, 4, 12
# 13.. stores and loads, load right after store, load-use
    li   x20, 0x100
    li   x21, 0x11223344
    sw   x21, 0(x20)
    lw   x22, 0(x20)
    addi x22, x22, 1        # load-use stall
    CHK x22, 0x11223345, 13
    li   x21, 0x80
    sb   x21, 1(x20)
    lb   x22, 1(x20)
    CHK x22, -128, 14
    lbu  x22, 1(x20)
    CHK x22, 128, 15
    li   x21, 0x8001
    sh   x21, 2(x20)
    lh   x22, 2(x20)
    CHK x22, -32767, 16
    lhu  x22, 2(x20)
    CHK x22, 0x8001, 17
    lw   x22, 0(x20)
    CHK x22, 0x80018044, 18
    lw   x23, 0(x20)
    sw   x23, 4(x20)        # load-use into store data
    lw   x24, 4(x20)
    beq  x24, x23, 1f       # load-use into branch
    li   a0, 19
    j    fail
1:
# 20.. branches taken / not taken, wrong path flushed
    li   x25, 0
    beq  x1, x1, 1f
    addi x25, x25, 1
    addi x25, x25, 1
1:  bne  x1, x2, 1f
    addi x25, x25, 1
1:  blt  x7, x1, 1f
    addi x25, x25, 1
1:  bge  x1, x7, 1f
    addi x25, x25, 1
1:  bltu x1, x7, 1f
    addi x25, x25, 1
1:  bgeu x7, x1, 1f
    addi x25, x25, 1
1:  beq  x1, x2, fail_nt
    bge  x7, x1, fail_nt
    bltu x7, x1, fail_nt
    CHK x25, 0, 20
# 21 jal / jalr (odd offset, bit 0 cleared), link register used right away
    li   x26, 0
    jal  ra, sub1
    CHK x26, 42, 21
    li   a0, 0x600
    slli a0, a0, 4
    addi a0, a0, 0xD        # 0x600D = pass
done: j done
sub1:
    addi x26, x0, 42
    jalr x0, 1(ra)
fail_nt:
    li   a0, 22
fail:
    j    fail
