# RV32F (floating point) on the pipelined CPU, self-checking, part 2: compares, classify, conversions.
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

    li   t0, 0x3F800000          # 1.0
    fmv.w.x f5, t0
    li   t0, 0x40400000          # 3.0
    fmv.w.x f6, t0
    li   t0, 0x40000000          # 2.0
    fmv.w.x f7, t0
    li   t0, 0xC0000000          # -2.0
    fmv.w.x f8, t0
    li   t0, 0xC0200000          # -2.5
    fmv.w.x f9, t0
    # ---- 16-18: compares write an x register ----
    li   a0, 16
    feq.s t1, f1, f1             # 1
    li   t2, 1
    bne  t1, t2, fail

    li   a0, 17
    flt.s t1, f8, f1             # -2.0 < 1.5 -> 1
    bne  t1, t2, fail
    flt.s t1, f1, f8             # 1.5 < -2.0 -> 0
    bnez t1, fail

    li   a0, 18
    fle.s t1, f1, f1             # 1
    beqz t1, fail

    # ---- 19-20: classify ----
    li   a0, 19
    fclass.s t1, f1              # positive normal -> bit 6
    li   t2, 0x40
    bne  t1, t2, fail

    li   a0, 20
    fclass.s t1, f8              # negative normal -> bit 1
    li   t2, 0x02
    bne  t1, t2, fail

    # ---- 21-25: conversions ----
    li   a0, 21
    li   t0, -7
    fcvt.s.w f4, t0              # -7 -> -7.0 (reads an x register)
    fmv.x.w t1, f4
    li   t2, 0xC0E00000
    bne  t1, t2, fail

    li   a0, 22
    li   t0, 3000000000
    fcvt.s.wu f4, t0             # unsigned 3e9 -> 0x4F32D05E
    fmv.x.w t1, f4
    li   t2, 0x4F32D05E
    bne  t1, t2, fail

    li   a0, 23
    li   t0, 0xC0200000          # -2.5
    fmv.w.x f9, t0
    fcvt.w.s t1, f9, rtz         # round towards zero -> -2
    li   t2, -2
    bne  t1, t2, fail

    li   a0, 24
    fcvt.w.s t1, f9, rne         # ties to even -> -2
    li   t2, -2
    bne  t1, t2, fail
    fcvt.w.s t1, f9, rdn         # round down -> -3
    li   t2, -3
    bne  t1, t2, fail

    li   a0, 25
    fcvt.wu.s t1, f7, rtz        # 2.0 -> 2 (unsigned)
    li   t2, 2
    bne  t1, t2, fail

    li   a0, 0x600D              # all passed
end:
    j    end

fail:
    j    fail                    # a0 = number of the check that failed
