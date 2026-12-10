# pmp: physical memory protection through Honglin's privilege_unit
# entry 0 = region under test, entry 1 = whole address space RWX (so U-mode code can still run)
# handler records the last non-ecall trap (s2 mcause, s3 mepc, s4 mtval) and counts traps in s6
# a0 = 0x600D if all pass, 0xBADn if check n fails
.text
.globl main
main:
    la      t0, trap
    csrw    mtvec, t0
    li      s6, 0
    li      t5, 0x1000              # data region under test: 16 bytes at 0x1000
    li      s10, 0x11223344
    sw      s10, 0(t5)              # known value, written in M before any restriction

    # entry 1: allow-all, NAPOT over the whole address space
    li      t0, -1
    csrw    pmpaddr1, t0
    # entry 0: NAPOT 16 bytes at 0x1000 -> (0x1000 >> 2) | ((16 >> 3) - 1) = 0x401
    li      t0, 0x401
    csrw    pmpaddr0, t0

    # 1: U-mode load from a region with no R -> cause 5, mtval = address, rd unchanged
    li      t0, 0x1F18              # entry 1 = 0x1F (NAPOT RWX), entry 0 = 0x18 (NAPOT, no RWX)
    csrw    pmpcfg0, t0
    li      s2, 0
    li      t2, 0x77
    li      t0, 0x1800
    csrc    mstatus, t0             # MPP = U
    la      t0, u1
    csrw    mepc, t0
    mret
u1: lw      t2, 0(t5)               # denied: handler skips it
    ecall                           # back to M
    li      a0, 0xBAD1
    li      t1, 5
    bne     s2, t1, fail
    bne     s4, t5, fail            # mtval = the address
    li      t1, 0x77
    bne     t2, t1, fail            # rd not written

    # 2: U-mode store to a read-only region -> cause 7, memory unchanged
    li      t0, 0x1F19              # entry 0 = NAPOT, R only
    csrw    pmpcfg0, t0
    li      s2, 0
    li      t1, 0xDEAD
    li      t0, 0x1800
    csrc    mstatus, t0             # MPP = U
    la      t0, u2
    csrw    mepc, t0
    mret
u2: sw      t1, 0(t5)               # denied: handler skips it
    ecall                           # back to M
    li      a0, 0xBAD2
    li      t1, 7
    bne     s2, t1, fail
    bne     s4, t5, fail
    lw      t2, 0(t5)
    bne     t2, s10, fail           # memory still holds the known value

    # 3: U-mode fetch from a region with R W but no X -> cause 1, mepc = mtval = the target
    la      t0, noexec
    srli    t0, t0, 2
    ori     t0, t0, 1               # NAPOT 16 bytes at noexec
    csrw    pmpaddr0, t0
    li      t0, 0x1F1B              # entry 0 = NAPOT, R W, no X
    csrw    pmpcfg0, t0
    la      s8, r3                  # where the handler resumes, in M
    li      s2, 0
    li      t0, 0x1800
    csrc    mstatus, t0             # MPP = U
    la      t0, noexec
    csrw    mepc, t0
    mret
r3: li      a0, 0xBAD3
    li      t1, 1
    bne     s2, t1, fail
    la      t1, noexec
    bne     s3, t1, fail
    bne     s4, t1, fail

    # 4: M-mode load from a no-RWX region that is NOT locked -> allowed, no trap
    li      t0, 0x401
    csrw    pmpaddr0, t0
    li      t0, 0x1F18              # entry 0 = NAPOT, no RWX, L = 0
    csrw    pmpcfg0, t0
    mv      s9, s6                  # trap count before
    li      t2, 0
    lw      t2, 0(t5)
    li      a0, 0xBAD4
    bne     s6, s9, fail            # no trap taken
    bne     t2, s10, fail           # value read

    # 5: M-mode load from a LOCKED no-RWX region -> cause 5 (must be last: L can't be cleared until reset)
    li      t0, 0x1F98              # entry 0 = L | NAPOT, no RWX
    csrw    pmpcfg0, t0
    li      s2, 0
    li      t2, 0x77
    lw      t2, 0(t5)               # denied even in M
    li      a0, 0xBAD5
    li      t1, 5
    bne     s2, t1, fail
    li      t1, 0x77
    bne     t2, t1, fail

    li      a0, 0x600D
fail:
    j       fail

    # code block for check 3: never executed, only fetched (and denied) in U-mode
    .balign 16
noexec:
    nop
    nop
    nop
    nop

trap:
    csrr    t6, mcause
    li      t3, 8
    beq     t6, t3, ecall_u         # ecall from U: return to M, keep the record
    mv      s2, t6
    csrr    s3, mepc
    csrr    s4, mtval
    addi    s6, s6, 1
    li      t3, 1
    beq     t6, t3, fetch_fault     # instruction access fault: mepc can't be fetched
    addi    t3, s3, 4               # anything else: skip the instruction, same mode
    csrw    mepc, t3
    mret
ecall_u:
    csrr    t3, mepc
    addi    t3, t3, 4
    csrw    mepc, t3
    li      t3, 0x1800
    csrs    mstatus, t3             # MPP = M
    mret
fetch_fault:
    csrw    mepc, s8                # recovery address set by check 3
    li      t3, 0x1800
    csrs    mstatus, t3             # MPP = M
    mret