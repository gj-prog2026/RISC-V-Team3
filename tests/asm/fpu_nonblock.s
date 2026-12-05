# RV32F non-blocking behaviour, self-checking.
# The FPU runs alongside the pipeline: results can arrive late and out of order, and are
# written through a second register file write port. These checks target the scoreboard.
# Each check puts its number in a0 and jumps to fail if the result is wrong.
# If everything passes, a0 = 0x600D.
# EXPECT 0x600D

.text
.globl main
main:
    li      t0, 0x2000              # mstatus.FS = initial: FP instructions are allowed (privilege)
    csrs    mstatus, t0
    li      t0, 0
    li   t0, 0x3F800000          # 1.0
    fmv.w.x f1, t0
    li   t0, 0x40400000          # 3.0
    fmv.w.x f2, t0
    li   t0, 0x3FC00000          # 1.5
    fmv.w.x f3, t0

    # ---- 1: independent integer work runs while a divide is in the FPU ----
    li   a0, 1
    fdiv.s f4, f1, f2            # 1/3, takes many cycles
    li   t1, 0
    addi t1, t1, 1               # these don't need f4, so they run straight away
    addi t1, t1, 2
    addi t1, t1, 3
    addi t1, t1, 4
    li   t2, 10
    bne  t1, t2, fail
    fmv.x.w t3, f4               # RAW: waits for the divide
    li   t2, 0x3EAAAAAB
    bne  t3, t2, fail

    # ---- 2: out-of-order completion (slow divide, then a fast add) ----
    li   a0, 2
    fdiv.s f5, f1, f2            # slow
    fadd.s f6, f3, f3            # fast, different unit: finishes first (3.0)
    fmv.x.w t3, f6
    li   t2, 0x40400000
    bne  t3, t2, fail
    fmv.x.w t3, f5
    li   t2, 0x3EAAAAAB
    bne  t3, t2, fail

    # ---- 3: WAW between two FPU ops (newer result must win) ----
    li   a0, 3
    fdiv.s f7, f1, f2            # slow, writes f7
    fadd.s f7, f3, f3            # newer write to f7 must wait, then win: 3.0
    fmv.x.w t3, f7
    li   t2, 0x40400000
    bne  t3, t2, fail

    # ---- 4: WAW between an FPU op and a normal pipeline write ----
    li   a0, 4
    fdiv.s f8, f1, f2            # slow, writes f8
    li   t0, 0x41200000          # 10.0
    fmv.w.x f8, t0               # pipeline write to f8 must not be overwritten by the late divide
    fmv.x.w t3, f8
    bne  t3, t0, fail

    # ---- 5: x-register results through the second write port ----
    li   a0, 5
    feq.s t4, f3, f3             # 1, written by the FPU
    addi t5, t4, 1               # RAW on an x register the FPU is computing -> 2
    li   t2, 2
    bne  t5, t2, fail
    flt.s t4, f3, f1             # 1.5 < 1.0 = 0
    li   t4, 7                   # WAW on an x register: the li must win
    li   t2, 7
    bne  t4, t2, fail
    fclass.s zero, f3            # x0 destination: nothing is written, nothing waits
    bnez zero, fail

    # ---- 6: same unit twice (the second waits for in_ready), other units overlap ----
    li   a0, 6
    fdiv.s f9, f1, f2            # divsqrt unit busy
    fsqrt.s f10, f3              # same unit: waits in Execute until it's free
    fmul.s f11, f3, f3           # 2.25
    fmv.x.w t3, f11
    li   t2, 0x40100000
    bne  t3, t2, fail
    fmv.x.w t3, f9
    li   t2, 0x3EAAAAAB
    bne  t3, t2, fail
    fmv.x.w t3, f10              # sqrt(1.5) = 0x3F9CC471
    li   t2, 0x3F9CC471
    bne  t3, t2, fail

    # ---- 7: fflags read while a divide is still running must wait for its flags ----
    li   a0, 7
    fsflags zero
    fdiv.s f12, f1, f2           # inexact -> NX, arrives later
    frflags t3                   # must see NX
    li   t2, 0x01
    bne  t3, t2, fail

    # ---- 8: fsw of a register the FPU is still computing ----
    li   a0, 8
    li   s0, 0x100
    fdiv.s f13, f2, f2           # 1.0
    fsw  f13, 0(s0)
    lw   t3, 0(s0)
    li   t2, 0x3F800000
    bne  t3, t2, fail

    # ---- 9: an FP op on the wrong path after a taken branch is never sent to the FPU ----
    li   a0, 9
    fdiv.s f14, f1, f2           # 1/3
    j    skip9
    fadd.s f14, f3, f3           # wrong path: must not write f14
    fadd.s f14, f3, f3
skip9:
    fmv.x.w t3, f14
    li   t2, 0x3EAAAAAB
    bne  t3, t2, fail

    # ---- 10: a long chain mixing FPU results and pipeline values ----
    li   a0, 10
    fdiv.s f15, f2, f1           # 3.0
    fmul.s f16, f15, f15         # 9.0  (RAW on the divide)
    fcvt.w.s t3, f16             # 9    (x result through the second port)
    addi t3, t3, 1               # 10   (RAW on that)
    li   t2, 10
    bne  t3, t2, fail

    li   a0, 0x600D              # all passed
end:
    j    end

fail:
    j    fail                    # a0 = number of the check that failed
