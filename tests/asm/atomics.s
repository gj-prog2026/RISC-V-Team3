# extension A test on the full pipeline: AMOs, LR/SC, results used right away
# a0 = 0xA7 if every part passes, 0xBADn if part n fails
.text
.globl main
main:
    li      s0, 0x4000
    li      t1, 5
    sw      t1, 0(s0)

    # part 1: amoadd returns the old value, memory gets the sum
    li      t2, 3
    amoadd.w a1, t2, (s0)
    addi    a1, a1, 0
    li      t3, 5
    bne     a1, t3, fail1
    lw      a2, 0(s0)
    li      t3, 8
    bne     a2, t3, fail1

    # part 2: back to back AMOs
    li      t2, 0xF0
    amoswap.w a3, t2, (s0)
    amoor.w   a4, t1, (s0)
    amoand.w  a5, t2, (s0)
    li      t3, 8
    bne     a3, t3, fail2
    li      t3, 0xF0
    bne     a4, t3, fail2
    li      t3, 0xF5
    bne     a5, t3, fail2
    lw      a2, 0(s0)
    li      t3, 0xF0
    bne     a2, t3, fail2

    # part 3: signed / unsigned min and max
    li      t2, -1
    amomax.w  a3, t2, (s0)
    amomaxu.w a4, t2, (s0)
    amomin.w  a5, t1, (s0)
    amominu.w a6, t1, (s0)
    li      t3, 0xF0
    bne     a3, t3, fail3
    bne     a4, t3, fail3
    bne     a5, t2, fail3
    bne     a6, t2, fail3
    lw      a2, 0(s0)
    bne     a2, t1, fail3

    # part 4: lr/sc pass, then a second sc fails
    lr.w    a3, (s0)
    addi    a3, a3, 1
    sc.w    a4, a3, (s0)
    sc.w    a5, a3, (s0)
    bne     a4, zero, fail4
    beq     a5, zero, fail4
    lw      a2, 0(s0)
    li      t3, 6
    bne     a2, t3, fail4

    # part 5: a store between lr and sc breaks the reservation
    lr.w    a3, (s0)
    sw      t1, 0(s0)
    sc.w    a4, t2, (s0)
    beq     a4, zero, fail5
    lw      a2, 0(s0)
    bne     a2, t1, fail5

    li      a0, 0xA7
done:
    j       done

fail1:
    li      a0, 0xBAD1
    j       fail1
fail2:
    li      a0, 0xBAD2
    j       fail2
fail3:
    li      a0, 0xBAD3
    j       fail3
fail4:
    li      a0, 0xBAD4
    j       fail4
fail5:
    li      a0, 0xBAD5
    j       fail5