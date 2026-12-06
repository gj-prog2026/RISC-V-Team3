# SDRAM diagnostic for the DE10-Lite (boot rom at 0xBFC00000, cpu at 12.5 MHz)
# Writes 16 words at 0x80000000 with value {0xB0nn, 0xA0nn} (nn = word number), so
# the high half (2nd beat, odd column) and low half (1st beat, even column) of every
# word are different and easy to tell apart. The data cache is write-through, so
# every sw goes straight to the SDRAM. Then it reads the 16 words back (the first
# lw misses and the cache refills from the SDRAM) and prints them, one per line:
#   n VVVVVVVV          expected B0nnA0nn
# then a second pass at 0x80100000 (different row) so a one-off is easy to spot.
# a0 = 0x600D if every word matched, 0xBAD1 if not.

.equ UART, 0x10000000

.text
.globl main
main:
    li      s0, UART
    li      t0, 0x83
    sw      t0, 0x0C(s0)        # LCR, DLAB = 1 to reach the divisor
    li      t0, 7
    sw      t0, 0x00(s0)        # DLL = 7, 12.5 MHz / (16 x 7) = 111600 baud
    sw      zero, 0x04(s0)      # DLM = 0
    li      t0, 0x03
    sw      t0, 0x0C(s0)        # LCR, DLAB = 0, 8N1
    li      a0, 0
    li      s9, 0x600D          # result, changed to 0xBAD1 on any mismatch
    li      s1, 0x80000000
    jal     ra, pass
    li      s1, 0x80100000
    jal     ra, pass
    mv      a0, s9
done:
    j       done

# one pass at base s1
pass:
    mv      s10, ra
    li      a1, '\r'
    jal     ra, putc
    li      a1, '\n'
    jal     ra, putc
    # write 16 words
    li      s2, 0
    li      s3, 0xB000A000
    li      s4, 0x00010001
    mv      t0, s1
    mv      t1, s3
w:  sw      t1, 0(t0)
    addi    t0, t0, 4
    add     t1, t1, s4
    addi    s2, s2, 1
    li      t2, 16
    bne     s2, t2, w
    # read them back and print
    li      s2, 0
    mv      t0, s1
    mv      t6, s3
r:  lw      s5, 0(t0)
    beq     s5, t6, 1f
    li      s9, 0xBAD1
1:  li      a1, '0'
    add     a1, a1, s2
    li      t3, '9'
    ble     a1, t3, 2f
    addi    a1, a1, 'A'-'9'-1
2:  jal     ra, putc
    li      a1, ' '
    jal     ra, putc
    li      s6, 8
h:  srli    a1, s5, 28
    addi    a1, a1, '0'
    li      t3, '9'
    ble     a1, t3, 3f
    addi    a1, a1, 'A'-'9'-1
3:  jal     ra, putc
    slli    s5, s5, 4
    addi    s6, s6, -1
    bnez    s6, h
    li      a1, '\r'
    jal     ra, putc
    li      a1, '\n'
    jal     ra, putc
    addi    t0, t0, 4
    add     t6, t6, s4
    addi    s2, s2, 1
    li      t2, 16
    bne     s2, t2, r
    mv      ra, s10
    ret

putc:                               # wait for THRE, then write THR (uses t4 only)
    lw      t4, 0x14(s0)
    andi    t4, t4, 0x20
    beqz    t4, putc
    sw      a1, 0x00(s0)
    ret
