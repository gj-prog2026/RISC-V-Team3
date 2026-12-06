# board C: RAM check. Writes 4 KB at 0x1000 (bigger than the data cache, so reads really
# come from SDRAM), reads it back, then checks byte stores. Repeats forever.
# Pass: HEX = 600Dxx (xx = passes done, keeps counting), all LEDs on.
# Fail: HEX = BADnnn (nnn = number of wrong words), LEDs off, stops.
.equ RAM,   0x00001000
.equ WORDS, 1024
.equ GPIO,  0x10002000
.equ SEG7,  0x10003000

.text
.globl main
main:
    li      s0, RAM
    li      s1, SEG7
    li      s2, GPIO
    li      s5, 0               # passes done
    li      s6, 0xA5A5A5A5      # pattern key
    li      s7, WORDS

again:
    # 1. write: word = its address ^ key ^ pass number (different every pass)
    li      t0, 0
    mv      t2, s0
1:  xor     t3, t2, s6
    xor     t3, t3, s5
    sw      t3, 0(t2)
    addi    t2, t2, 4
    addi    t0, t0, 1
    bne     t0, s7, 1b

    # 2. read back and count wrong words
    li      s4, 0
    li      t0, 0
    mv      t2, s0
2:  lw      t4, 0(t2)
    xor     t3, t2, s6
    xor     t3, t3, s5
    beq     t3, t4, 3f
    addi    s4, s4, 1
3:  addi    t2, t2, 4
    addi    t0, t0, 1
    bne     t0, s7, 2b

    # 3. byte stores into one word, read back as a word
    li      t3, 0x11
    sb      t3, 0(s0)
    li      t3, 0x22
    sb      t3, 1(s0)
    li      t3, 0x33
    sb      t3, 2(s0)
    li      t3, 0x44
    sb      t3, 3(s0)
    lw      t4, 0(s0)
    li      t3, 0x44332211
    beq     t3, t4, 4f
    addi    s4, s4, 1

4:  bnez    s4, bad
    andi    t0, s5, 0xFF
    li      t1, 0x600D00
    or      t0, t0, t1
    sw      t0, 0(s1)           # 600Dxx
    li      t0, 0x3FF
    sw      t0, 0(s2)           # all LEDs on
    addi    s5, s5, 1
    j       again

bad:
    li      t1, 0xFFF
    and     t0, s4, t1
    li      t1, 0xBAD000
    or      t0, t0, t1
    sw      t0, 0(s1)           # BADnnn
    sw      zero, 0(s2)         # LEDs off
halt:
    j       halt