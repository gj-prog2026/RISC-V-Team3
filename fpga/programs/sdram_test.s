# SDRAM test for the DE10-Lite (needs top built with USE_SDRAM = 1)
# Prints over the UART at 115200 baud (16550 at 0x10000000), so open PuTTY first.
#
#  1. prints "SDRAM"
#  2. byte write test: sw a word, then sb into its second byte (checks the DQM byte masks)
#  3. fills 0x80000004 .. 0x84000000 with (address XOR 0x5A5A5A5A), one '.' every 4 MB
#  4. reads it all back and checks every word, one '.' every 4 MB
#  5. re-reads the byte test word (long since evicted from the cache, so it comes from SDRAM)
#  6. prints "OK" and sets a0 = 0x600D, or prints "FAIL", the bad address and the value
#     read, with a0 = 0xBAD1 (fill/read mismatch) or 0xBAD2 (byte write wrong)
# While running, a0 = how many MB have been done, so the HEX displays count up.
#
# The SDRAM ignores address bits 31:26, so 0x80000000 is the start of the 64 MB.
# The boot rom can only be fetched from, not loaded from, so every character is an li.
.equ UART, 0x10000000
.equ BASE, 0x80000000
.equ SIZE, 0x04000000          # 64 MB (make this small to run it in simulation)

.macro PUTC ch
    li      a1, \ch
    jal     ra, putc
.endm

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
    PUTC    '\r'
    PUTC    '\n'
    PUTC    'S'
    PUTC    'D'
    PUTC    'R'
    PUTC    'A'
    PUTC    'M'
    PUTC    ' '

    # ---- byte write test ----
    li      s1, BASE
    li      t1, 0x11223344
    sw      t1, 0(s1)
    li      t2, 0xAB
    sb      t2, 1(s1)               # word should now be 0x1122AB44

    # ---- fill ----
    li      s2, BASE+SIZE
    li      s3, 0x5A5A5A5A
    addi    t0, s1, 4
fill:
    xor     t1, t0, s3
    sw      t1, 0(t0)
    addi    t0, t0, 4
    jal     ra, progress
    bne     t0, s2, fill

    PUTC    ' '

    # ---- check ----
    addi    t0, s1, 4
check:
    lw      t1, 0(t0)
    xor     t2, t0, s3
    bne     t1, t2, fail_word
    addi    t0, t0, 4
    jal     ra, progress
    bne     t0, s2, check

    # ---- byte test word, now read back from the SDRAM ----
    lw      t1, 0(s1)
    li      t2, 0x1122AB44
    mv      t0, s1
    bne     t1, t2, fail_byte

    PUTC    ' '
    PUTC    'O'
    PUTC    'K'
    PUTC    '\r'
    PUTC    '\n'
    li      a0, 0x600D
done:
    j       done

fail_byte:
    li      s4, 0xBAD2
    j       fail
fail_word:
    li      s4, 0xBAD1
fail:
    mv      s5, t0                  # bad address
    PUTC    ' '
    PUTC    'F'
    PUTC    'A'
    PUTC    'I'
    PUTC    'L'
    PUTC    ' '
    li      s8, 2                   # print the address, then the value read (t1)
hexword:
    li      s6, 8                   # print s5 as 8 hex digits
hex:
    srli    a1, s5, 28
    addi    a1, a1, '0'
    li      t3, '9'
    ble     a1, t3, 1f
    addi    a1, a1, 'A'-'9'-1
1:  jal     ra, putc
    slli    s5, s5, 4
    addi    s6, s6, -1
    bnez    s6, hex
    mv      s5, t1
    PUTC    ' '
    addi    s8, s8, -1
    bnez    s8, hexword
    PUTC    '\r'
    PUTC    '\n'
    mv      a0, s4
    j       done

progress:                           # every 4 MB: print '.', a0 = MB done
    slli    t5, t0, 10              # low 22 bits of the address
    bnez    t5, 2f
    mv      s7, ra
    srli    a0, t0, 20
    andi    a0, a0, 0x3F
    PUTC    '.'
    mv      ra, s7
    ret
2:  srli    t6, t0, 20              # a0 = MB done, updated every word is fine
    andi    a0, t6, 0x3F
    ret

putc:                               # wait for THRE, then write THR (uses t4 only)
    lw      t4, 0x14(s0)
    andi    t4, t4, 0x20
    beqz    t4, putc
    sw      a1, 0x00(s0)
    ret
