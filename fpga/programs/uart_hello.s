# board C: UART check. Prints "BOARD C UART OK n" every half second (n = 0..F),
# and shows the line count on the 7-segment. 115200 8N1 (12.5 MHz / (16 x 7) = 111600 baud).
.equ UART, 0x10000000           # 16550, registers 4 bytes apart: +0x00 THR/DLL, +0x04 DLM, +0x0C LCR, +0x14 LSR
.equ SEG7, 0x10003000

.macro PUTC ch
    li      a1, \ch
    jal     ra, putc
.endm

.text
.globl main
main:
    li      s0, UART
    li      s1, SEG7
    li      t0, 0x83
    sw      t0, 0x0C(s0)        # LCR: DLAB = 1 (divisor access), 8N1
    li      t0, 7
    sw      t0, 0x00(s0)        # DLL = 7
    sw      zero, 0x04(s0)      # DLM = 0
    li      t0, 0x03
    sw      t0, 0x0C(s0)        # LCR: DLAB = 0, 8N1
    li      s2, 0               # line counter

loop:
    sw      s2, 0(s1)           # count on the 7-segment
    PUTC    'B'
    PUTC    'O'
    PUTC    'A'
    PUTC    'R'
    PUTC    'D'
    PUTC    ' '
    PUTC    'C'
    PUTC    ' '
    PUTC    'U'
    PUTC    'A'
    PUTC    'R'
    PUTC    'T'
    PUTC    ' '
    PUTC    'O'
    PUTC    'K'
    PUTC    ' '
    andi    a1, s2, 0xF         # last hex digit of the counter
    li      t1, 10
    blt     a1, t1, 1f
    addi    a1, a1, 7           # 10..15 -> 'A'..'F'
1:  addi    a1, a1, '0'
    jal     ra, putc
    PUTC    '\r'
    PUTC    '\n'
    addi    s2, s2, 1
    li      t3, 2000000         # about half a second at 12.5 MHz
2:  addi    t3, t3, -1
    bnez    t3, 2b
    j       loop

putc:                           # wait until the transmitter is empty (LSR.THRE), then send a1
    lw      t1, 0x14(s0)
    andi    t1, t1, 0x20
    beqz    t1, putc
    sw      a1, 0x00(s0)
    ret