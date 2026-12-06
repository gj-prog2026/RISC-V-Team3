# Regression test for a bug found by a stress test (1 Dec):
# an FPU instruction finished and wrote its register through the FPU's own write port,
# then an OLDER instruction that was still in the pipeline (frozen by a data-cache miss)
# wrote the same register afterwards and wiped out the newer FPU result.
# Fix: fp_hazard holds an FPU instruction in Decode while an older instruction in
# Execute/Memory/Writeback is still going to write its destination register.
# The bug only shows with the data cache on (DATA_CACHE = 1), because it needs a cache miss.
# Each check puts its number in a0 and jumps to fail if the result is wrong.
# If everything passes, a0 = 0x600D.
# EXPECT 0x600D

.text
.globl main
main:
    li      t0, 0x2000              # mstatus.FS = initial: FP instructions are allowed (privilege)
    csrs    mstatus, t0
    li      t0, 0
    li   t1, 0x3F800000          # 1.0
    fmv.w.x f1, t1

    # ---- 1: the original failing loop: f2 = 0, then add 1.0 ten times next to a load ----
    li   a0, 1
    li   s0, 0x100
    fmv.w.x f2, zero             # older pipeline write to f2
    li   t0, 0
loop1:
    lw   t2, 0(s0)               # cache miss on the first pass freezes the pipeline
    fadd.s f2, f2, f1            # newer FPU write to f2
    addi t0, t0, 1
    li   t6, 10
    blt  t0, t6, loop1
    fcvt.w.s t3, f2
    li   t6, 10
    bne  t3, t6, fail

    # ---- 2: older pipeline write to an f register right before an FPU op to the same one ----
    li   a0, 2
    li   s1, 0x400               # different cache line: another miss
    li   t1, 0x40400000          # 3.0
    fmv.w.x f3, t1               # older write to f3
    lw   t2, 0(s1)               # miss: freezes the pipeline with fmv f3 still on its way
    fadd.s f3, f1, f1            # newer: f3 = 2.0, must win
    fmv.x.w t3, f3
    li   t6, 0x40000000
    bne  t3, t6, fail

    # ---- 3: the same for an x register (older li, newer feq through the FPU) ----
    li   a0, 3
    li   s2, 0x800
    li   t4, 99                  # older write to t4
    lw   t2, 0(s2)               # miss
    feq.s t4, f1, f1             # newer: t4 = 1 (FPU result to an x register), must win
    li   t6, 1
    bne  t4, t6, fail

    # ---- 4: older flw (a load that misses) and a newer FPU write to the same f register ----
    li   a0, 4
    li   s3, 0xC00
    flw  f4, 0(s3)               # older write to f4 (misses in the cache)
    fadd.s f4, f1, f1            # newer: f4 = 2.0, must win
    fmv.x.w t3, f4
    li   t6, 0x40000000
    bne  t3, t6, fail

    li   a0, 0x600D              # all passed
end:
    j    end

fail:
    j    fail                    # a0 = number of the check that failed
