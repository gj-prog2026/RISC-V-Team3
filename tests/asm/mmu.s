# mmu: Sv32 translation in S-mode (Ginger's mmu_top + Honglin's privilege_unit)
# page tables (root at 0x10000):
#   VA 0xBFC00000 4 MB -> PA 0xBFC00000  rx   (this rom, so S-mode can run it)
#   VA 0x40000000 4 MB -> PA 0x00000000  rw
#   VA 0x40400000      -> invalid
#   VA 0x40800000      -> level-0 table at 0x11000, page 0 -> PA 0x2000 rw
#   VA 0x40C00000 4 MB -> PA 0x00000000  read only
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

    li      t5, 0x10000             # root table
    li      t0, 0x2FF0004B
    li      t4, 0x10BFC
    sw      t0, 0(t4)               # [0x2FF]
    li      t0, 0xC7
    sw      t0, 0x400(t5)           # [0x100]
    sw      zero, 0x404(t5)         # [0x101]
    li      t0, 0x4401
    sw      t0, 0x408(t5)           # [0x102] -> table at 0x11000
    li      t0, 0x43
    sw      t0, 0x40C(t5)           # [0x103]
    li      t0, 0x8C7
    li      t4, 0x11000
    sw      t0, 0(t4)               # level 0 [0] -> 0x2000
    li      t0, 0x80000010
    csrw    satp, t0
    sfence.vma
    li      t0, 0x1000              # MPP = S
    csrc    mstatus, t0
    li      t0, 0x800
    csrs    mstatus, t0
    la      t0, super
    csrw    mepc, t0
    mret

super:
    # 1: megapage store/load
    li      t0, 0x40000100
    li      t1, 0x12345678
    sw      t1, 0(t0)
    lw      t2, 0(t0)
    li      a0, 0xBAD1
    bne     t1, t2, fail
    # 2: two-level walk
    li      t0, 0x40800010
    li      t1, 0xCAFE
    sw      t1, 0(t0)
    lw      t2, 0(t0)
    li      a0, 0xBAD2
    bne     t1, t2, fail
    # 3: load from an invalid page: cause 13, mtval = va
    li      t0, 0x40400000
    lw      t2, 0(t0)
    li      a0, 0xBAD3
    li      t1, 13
    bne     s2, t1, fail
    bne     s4, t0, fail
    # 4: store to a read-only page: cause 15
    li      t0, 0x40C00000
    sw      t1, 0(t0)
    li      a0, 0xBAD4
    li      t1, 15
    bne     s2, t1, fail
    # 5: jump to an invalid page: instruction page fault, cause 12
    li      t0, 0x40400000
    jalr    ra, 0(t0)
    li      a0, 0xBAD5
    li      t1, 12
    bne     s2, t1, fail
    # 6: remap level 0 [0] to 0x3000 through the page tables' own mapping, sfence.vma, store again
    li      t0, 0x40011000
    li      t1, 0xCC7
    sw      t1, 0(t0)
    sfence.vma
    li      t0, 0x40800020
    li      t1, 0xBEEF
    sw      t1, 0(t0)
    ecall                           # back to M (bare addresses)
    # 7: the stores reached the right physical addresses
    li      a0, 0xBAD7
    li      t0, 0x100
    lw      t2, 0(t0)
    li      t1, 0x12345678
    bne     t1, t2, fail
    li      t0, 0x2010
    lw      t2, 0(t0)
    li      t1, 0xCAFE
    bne     t1, t2, fail
    li      t0, 0x3020
    lw      t2, 0(t0)
    li      t1, 0xBEEF
    bne     t1, t2, fail
    li      a0, 0x600D
fail:
    j       fail

trap:
    csrr    s2, mcause
    csrr    s3, mepc
    csrr    s4, mtval
    addi    s6, s6, 1
    li      t6, 12                  # instruction page fault: go back to the caller
    bne     s2, t6, 1f
    csrw    mepc, ra
    mret
1:  li      t6, 9                   # ecall from S: return in M
    bne     s2, t6, 2f
    li      t6, 0x1800
    csrs    mstatus, t6
2:  addi    s3, s3, 4
    csrw    mepc, s3
    mret
