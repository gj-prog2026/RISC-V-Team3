# RV32F (floating point) on the pipelined CPU, self-checking, part 1: arithmetic, fused multiply-add, sign injection, min/max.
# Each check puts its number in a0 and jumps to fail if the result is wrong,
# so a failing run ends with a0 = the number of the failed check.
# If everything passes, a0 = 0x600D.
# Constants are loaded as raw IEEE-754 bit patterns with li + fmv.w.x.
# (The tests are split into three programs because instr_mem holds 512 bytes.)
# EXPECT 0x600D

.text
.globl main
main:
    li      t0, 0x2000              # mstatus.FS = initial: FP instructions are allowed (privilege)
    csrs    mstatus, t0
    li      t0, 0
    li   t0, 0x3FC00000          # 1.5
    fmv.w.x f1, t0
    li   t0, 0x40100000          # 2.25
    fmv.w.x f2, t0
    li   t0, 0x3F000000          # 0.5
    fmv.w.x f3, t0

    # ---- 1: fmv.w.x / fmv.x.w round trip ----
    li   a0, 1
    fmv.x.w t1, f1
    li   t2, 0x3FC00000
    bne  t1, t2, fail

    # ---- 2-6: arithmetic ----
    li   a0, 2
    fadd.s f4, f1, f2            # 3.75
    fmv.x.w t1, f4               # f4 used straight away (forwarding from Memory)
    li   t2, 0x40700000
    bne  t1, t2, fail

    li   a0, 3
    fsub.s f4, f1, f2            # -0.75
    fmv.x.w t1, f4
    li   t2, 0xBF400000
    bne  t1, t2, fail

    li   a0, 4
    fmul.s f4, f1, f2            # 3.375
    fmv.x.w t1, f4
    li   t2, 0x40580000
    bne  t1, t2, fail

    li   a0, 5
    li   t0, 0x3F800000          # 1.0
    fmv.w.x f5, t0
    li   t0, 0x40400000          # 3.0
    fmv.w.x f6, t0
    fdiv.s f4, f5, f6            # 1/3 rounded to nearest = 0x3EAAAAAB
    fmv.x.w t1, f4
    li   t2, 0x3EAAAAAB
    bne  t1, t2, fail

    li   a0, 6
    li   t0, 0x40000000          # 2.0
    fmv.w.x f7, t0
    fsqrt.s f4, f7               # sqrt(2) = 0x3FB504F3
    fmv.x.w t1, f4
    li   t2, 0x3FB504F3
    bne  t1, t2, fail

    # ---- 7-10: fused multiply-add (uses rs3) ----
    li   a0, 7
    fmadd.s f4, f1, f2, f3       # 1.5*2.25 + 0.5 = 3.875
    fmv.x.w t1, f4
    li   t2, 0x40780000
    bne  t1, t2, fail

    li   a0, 8
    fmsub.s f4, f1, f2, f3       # 1.5*2.25 - 0.5 = 2.875
    fmv.x.w t1, f4
    li   t2, 0x40380000
    bne  t1, t2, fail

    li   a0, 9
    fnmsub.s f4, f1, f2, f3      # -(1.5*2.25) + 0.5 = -2.875
    fmv.x.w t1, f4
    li   t2, 0xC0380000
    bne  t1, t2, fail

    li   a0, 10
    fnmadd.s f4, f1, f2, f3      # -(1.5*2.25) - 0.5 = -3.875
    fmv.x.w t1, f4
    li   t2, 0xC0780000
    bne  t1, t2, fail

    # ---- 11-13: sign injection ----
    li   t0, 0xC0000000          # -2.0
    fmv.w.x f8, t0
    li   a0, 11
    fsgnj.s f4, f1, f8           # 1.5 with the sign of -2.0 = -1.5
    fmv.x.w t1, f4
    li   t2, 0xBFC00000
    bne  t1, t2, fail

    li   a0, 12
    fneg.s f4, f1                # fsgnjn.s f4, f1, f1 = -1.5
    fmv.x.w t1, f4
    li   t2, 0xBFC00000
    bne  t1, t2, fail

    li   a0, 13
    fabs.s f4, f8                # fsgnjx.s f4, f8, f8 = 2.0
    fmv.x.w t1, f4
    li   t2, 0x40000000
    bne  t1, t2, fail

    # ---- 14-15: min / max ----
    li   a0, 14
    fmin.s f4, f1, f8            # min(1.5, -2.0) = -2.0
    fmv.x.w t1, f4
    li   t2, 0xC0000000
    bne  t1, t2, fail

    li   a0, 15
    fmax.s f4, f1, f8            # 1.5
    fmv.x.w t1, f4
    li   t2, 0x3FC00000
    bne  t1, t2, fail

    li   a0, 0x600D              # all passed
end:
    j    end

fail:
    j    fail                    # a0 = number of the check that failed
