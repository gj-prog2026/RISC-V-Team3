# privilege: clint timer and software interrupts, wfi (Honglin's privilege_unit + clint)
# a0 = 0x600D if all pass, 0xBADn if check n fails
.equ CLINT,  0x02000000
.equ MSIP,   0x0000
.equ CMP,    0x02004000             # mtimecmp lo, hi at +4
.equ TIME,   0x0200C000             # mtime lo at -8 (0x0200BFF8)
.text
.globl main
main:
    la      t0, trap
    csrw    mtvec, t0
    li      s0, CLINT
    li      s1, CMP
    li      s4, TIME
    li      s6, 0
    li      t0, 0x88                # MTIE | MSIE
    csrw    mie, t0

    # PMP entry 0: whole address space, RWX for S/U (same as OpenSBI)
    # allow S/U-modes to read/write/execute anywhere (since PMP by default blocks it)
    li      t0, -1
    csrw    pmpaddr0, t0
    li      t0, 0x1F       # A = NAPOT, X W R = 111
    csrw    pmpcfg0, t0

    # 1: timer interrupts while summing 1..100 through memory: the sum must still be right
    li      s8, 120                 # gap between timer interrupts
    jal     ra, settimer
    csrsi   mstatus, 8              # MIE
    li      t1, 0                   # i
    li      t2, 100
    li      t5, 0x300
    sw      zero, 0(t5)
loop:
    addi    t1, t1, 1
    lw      t3, 0(t5)
    add     t3, t3, t1
    sw      t3, 0(t5)
    bne     t1, t2, loop
    csrci   mstatus, 8
    lw      t3, 0(t5)
    li      a0, 0xBAD1
    li      t4, 5050
    bne     t3, t4, fail
    li      t4, 2                   # at least 2 interrupts happened
    blt     s6, t4, fail
    li      t4, 0x80000007
    bne     s2, t4, fail

    # 2: software interrupt (msip): cause 0x80000003, taken straight away
    li      t0, -1
    sw      t0, 4(s1)               # stop the timer from part 1 (mtimecmp hi = max)
    li      s6, 0
    csrsi   mstatus, 8
    li      t0, 1
    sw      t0, MSIP(s0)
    nop
    nop
    nop
    csrci   mstatus, 8
    li      a0, 0xBAD2
    li      t4, 1
    bne     s6, t4, fail
    li      t4, 0x80000003
    bne     s2, t4, fail

    # 3: wfi with MIE = 0: waits for the timer, wakes without a trap
    li      s6, 0
    li      s8, 60
    jal     ra, settimer
    wfi
    csrr    t0, mip
    li      a0, 0xBAD3
    andi    t0, t0, 0x80            # MTIP is pending
    beqz    t0, fail
    bnez    s6, fail                # no trap was taken

    li      a0, 0x600D
fail:
    j       fail

settimer:                           # mtimecmp = mtime + s8
    lw      t0, -8(s4)
    add     t0, t0, s8
    li      t4, -1
    sw      t4, 0(s1)               # lo = max first so there is no early match
    sw      zero, 4(s1)             # hi = 0 (the tests finish long before mtime passes 2^32)
    sw      t0, 0(s1)
    ret

trap:
    csrr    s2, mcause
    addi    s6, s6, 1
    li      t6, 0x80000003
    bne     s2, t6, 1f
    sw      zero, MSIP(s0)          # software interrupt: clear it
    mret
1:  mv      s9, ra                  # timer: next one s8 cycles from now
    mv      s10, t0
    mv      s11, t4
    jal     ra, settimer
    mv      ra, s9
    mv      t0, s10
    mv      t4, s11
    mret
