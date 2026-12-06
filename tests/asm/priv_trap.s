# privilege: exceptions, mret and U-mode (Honglin's privilege_unit)
# the handler records mcause (s2), mepc (s3), mtval (s4), counts traps (s6) and skips the instruction
# a0 = 0x600D if all pass, 0xBADn if check n fails
.text
.globl main
main:
    la      t0, trap
    csrw    mtvec, t0
    li      s6, 0

    # PMP entry 0: whole address space, RWX for S/U (same as OpenSBI)
    # allow S/U-modes to read/write/execute anywhere (since PMP by default blocks it)
    li      t0, -1
    csrw    pmpaddr0, t0
    li      t0, 0x1F       # A = NAPOT, X W R = 111
    csrw    pmpcfg0, t0

    # 1: ecall from M: cause 11, mepc = the ecall, the next instruction is not run before the trap
    li      s5, 0
e1: ecall
    addi    s5, s5, 1
    li      a0, 0xBAD1
    li      t1, 11
    bne     s2, t1, fail
    la      t1, e1
    bne     s3, t1, fail
    bnez    s7, fail                # s7 = s5 seen by the handler, must be 0

    # 2: ebreak: cause 3, mtval = pc
e2: ebreak
    li      a0, 0xBAD2
    li      t1, 3
    bne     s2, t1, fail
    la      t1, e2
    bne     s4, t1, fail

    # 3: misaligned load: cause 4, mtval = address, rd not written
    li      t5, 0x200
    li      t0, 0x11
    li      t1, 0x22
    sw      t0, 0(t5)
    sw      t1, 4(t5)
    li      t2, 0x77
    lw      t2, 2(t5)
    li      a0, 0xBAD3
    li      t1, 4
    bne     s2, t1, fail
    li      t1, 0x202
    bne     s4, t1, fail
    li      t1, 0x77
    bne     t2, t1, fail

    # 4: misaligned store: cause 6, memory unchanged
    li      t0, -1
    sw      t0, 6(t5)
    li      a0, 0xBAD4
    li      t1, 6
    bne     s2, t1, fail
    lw      t0, 4(t5)
    li      t1, 0x22
    bne     t0, t1, fail

    # 5: illegal instruction: cause 2, mtval = the instruction
    .word   0xFFFFFFFF
    li      a0, 0xBAD5
    li      t1, 2
    bne     s2, t1, fail
    li      t1, -1
    bne     s4, t1, fail

    # 6: mret to U-mode, ecall from U (cause 8), csr access from U is illegal
    li      t0, 0x1800              # MPP = M
    csrc    mstatus, t0             # MPP = U
    la      t0, user
    csrw    mepc, t0
    mret
user:
    csrr    t0, mstatus             # illegal in U: cause 2
    li      a0, 0xBAD6
    li      t1, 2
    bne     s2, t1, fail
    ecall                           # cause 8, handler returns to M
    li      t1, 8
    bne     s2, t1, fail
    csrr    t0, mscratch            # works again: back in M
    li      t1, 7
    li      a0, 0xBAD7
    bne     s6, t1, fail

    li      a0, 0x600D
fail:
    j       fail

trap:
    mv      s7, s5
    csrr    s2, mcause
    csrr    s3, mepc
    csrr    s4, mtval
    addi    s6, s6, 1
    addi    t6, s3, 4
    csrw    mepc, t6
    li      t6, 8                   # after an ecall from U, return to M
    bne     s2, t6, 1f
    li      t6, 0x1800
    csrs    mstatus, t6
1:  mret        # return to mepc, in the mode held in MPP
