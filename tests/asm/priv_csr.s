# privilege: csr instructions (Honglin's privilege_unit, csr_file)
# a0 = 0x600D if all pass, 0xBADn if check n fails
.text
.globl main
main:
    la      t0, trap
    csrw    mtvec, t0

    # 1: misa = RV32 + I, M, A, F (0x40141121)
    csrr    t0, misa
    li      t1, 0x40141121
    li      a0, 0xBAD1
    bne     t0, t1, fail

    # 2: csrw then csrr straight after (the write must be seen)
    li      t0, 0x12345678
    csrw    mscratch, t0
    csrr    t1, mscratch
    li      a0, 0xBAD2
    bne     t0, t1, fail

    # 3: csrrs returns the old value and sets bits, csrrc clears them
    li      t2, 0xF0
    csrrs   t3, mscratch, t2
    li      a0, 0xBAD3
    bne     t3, t0, fail
    csrr    t3, mscratch
    li      t4, 0x123456F8
    bne     t3, t4, fail
    li      t2, 0x0F000008
    csrrc   zero, mscratch, t2
    csrr    t3, mscratch
    li      t4, 0x103456F0
    bne     t3, t4, fail

    # 4: immediate forms
    csrrwi  t3, mscratch, 21
    csrrsi  zero, mscratch, 8
    csrrci  zero, mscratch, 1
    csrr    t3, mscratch
    li      a0, 0xBAD4
    li      t4, 28
    bne     t3, t4, fail

    # 5: csrw of a register just loaded (load-use stall into a csr instruction)
    li      t5, 0x100
    li      t0, 0x0BADCAFE
    sw      t0, 0(t5)
    lw      t1, 0(t5)
    csrw    mscratch, t1
    csrr    t2, mscratch
    li      a0, 0xBAD5
    bne     t2, t0, fail

    # 6: mcycle and minstret count up
    csrr    t0, mcycle
    csrr    t1, minstret
    nop
    csrr    t2, mcycle
    csrr    t3, minstret
    li      a0, 0xBAD6
    bleu    t2, t0, fail
    bleu    t3, t1, fail

    # 7: a csr that doesn't exist is an illegal instruction (cause 2, mtval = the instruction)
    li      s6, 0
    csrr    t0, 0x7C0
    li      a0, 0xBAD7
    li      t1, 1
    bne     s6, t1, fail
    li      t1, 2
    bne     s2, t1, fail
    li      t1, 0x7C0022F3          # csrr t0, 0x7C0
    bne     s4, t1, fail

    # 8: mtvec ignores a vector mode it doesn't support (2 reads back as 0)
    la      t0, trap
    ori     t1, t0, 2
    csrw    mtvec, t1
    csrr    t2, mtvec
    li      a0, 0xBAD8
    bne     t2, t0, fail

    li      a0, 0x600D
fail:
    j       fail

trap:                               # record cause/epc/tval, skip the instruction
    csrr    s2, mcause
    csrr    s3, mepc
    csrr    s4, mtval
    addi    s6, s6, 1
    addi    s3, s3, 4
    csrw    mepc, s3
    mret
