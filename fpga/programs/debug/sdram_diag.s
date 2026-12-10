# SDRAM diagnostic for the DE10-Lite (build: ./build.sh programs/debug/sdram_diag.s --program)
#
# Writes 16 words to SDRAM, word n = 0xB00n_A0nn (top half B00n, bottom half A0nn),
# then reads them back. The d-cache is write-through and doesn't allocate on a store,
# so the stores go straight to the SDRAM and the loads miss and are filled from it.
#
# Result on HEX5..HEX0 (a0[23:0]):
#   00600D        all 16 words correct
#   Fnhhhh        first wrong word: F, its index n (0-F), then the bottom half it read
#                 e.g. F1B000 = word 1's bottom half read as B000 (should be A001)
#   Enhhhh        bottom half right but top half wrong: E, index, the top half it read
# LEDR[9:0] shows a0[9:0].

.equ BASE, 0x00100000           # SDRAM (not uart 0x1xxxxxxx, clint 0x0200xxxx, plic 0x0Cxxxxxx)
.equ N,    16

.text
.globl main
main:
    li      s0, BASE
    li      s1, N
    li      s2, 0xB000          # top half of word 0
    li      s3, 0xA000          # bottom half of word 0

    # write word n = (0xB000 + n) << 16 | (0xA000 + n)
    li      t0, 0               # n
    mv      t1, s0              # address
wr_loop:
    add     t2, s2, t0
    slli    t2, t2, 16
    add     t3, s3, t0
    or      t2, t2, t3
    sw      t2, 0(t1)
    addi    t1, t1, 4
    addi    t0, t0, 1
    bne     t0, s1, wr_loop

    # read back and compare
    li      t0, 0
    mv      t1, s0
    li      t6, 0xFFFF
rd_loop:
    lw      t2, 0(t1)
    add     t3, s3, t0          # expected bottom half
    and     t4, t2, t6          # bottom half read
    bne     t4, t3, bad_low
    add     t3, s2, t0          # expected top half
    srli    t5, t2, 16          # top half read
    bne     t5, t3, bad_high
    addi    t1, t1, 4
    addi    t0, t0, 1
    bne     t0, s1, rd_loop

    li      a0, 0x600D          # pass
    j       done

bad_low:                        # a0 = F n hhhh (hhhh = bottom half read)
    li      a0, 0xF0
    j       report
bad_high:                       # a0 = E n hhhh (hhhh = top half read)
    li      a0, 0xE0
    mv      t4, t5
report:
    or      a0, a0, t0
    slli    a0, a0, 16
    or      a0, a0, t4

done:
    j       done
