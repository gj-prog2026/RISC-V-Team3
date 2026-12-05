# RV32F (floating point) on the pipelined CPU, self-checking, part 3: fflags/frm/fcsr CSRs, flw/fsw and hazards.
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
    # ---- 26-29: CSRs (fflags, frm, fcsr) ----
    li   a0, 26
    fsflags zero                 # clear the flags
    fdiv.s f4, f5, f6            # 1/3 is inexact -> NX
    frflags t1
    li   t2, 0x01
    bne  t1, t2, fail

    li   a0, 27
    fsflags zero
    fdiv.s f4, f1, f0            # f0 is still 0.0, so 1.5/0 -> +inf and DZ
    frflags t1
    li   t2, 0x08
    bne  t1, t2, fail
    fmv.x.w t1, f4
    li   t2, 0x7F800000
    bne  t1, t2, fail

    li   a0, 28
    fsflags zero
    fsqrt.s f4, f8               # sqrt(-2) -> canonical NaN and NV
    frflags t1
    li   t2, 0x10
    bne  t1, t2, fail
    fmv.x.w t1, f4
    li   t2, 0x7FC00000
    bne  t1, t2, fail

    li   a0, 29
    li   t0, 3                   # RUP, round up
    fsrm t0                      # frm = RUP
    fcvt.w.s t1, f9              # rm = dynamic, so -2.5 rounds up to -2
    li   t2, -2
    bne  t1, t2, fail
    li   t0, 2                   # RDN, round down
    fsrm t3, t0                  # swap: t3 = old frm (3), frm = RDN
    li   t2, 3
    bne  t3, t2, fail
    fcvt.w.s t1, f9              # now rounds down to -3
    li   t2, -3
    bne  t1, t2, fail
    frcsr t1                     # fcsr = {frm=010, fflags = NV from check 28 + NX from the two inexact fcvt}
    li   t2, 0x51
    bne  t1, t2, fail
    fscsr zero                   # back to RNE, flags cleared

    # ---- 30-34: memory and hazards ----
    li   s0, 0x100
    li   a0, 30
    fsw  f1, 0(s0)               # store 1.5
    flw  f10, 0(s0)              # load it back into another register
    fadd.s f11, f10, f10         # load-use on an f register -> 3.0
    fmv.x.w t1, f11
    li   t2, 0x40400000
    bne  t1, t2, fail

    li   a0, 31
    li   t0, 12
    sw   t0, 4(s0)
    lw   t1, 4(s0)
    fcvt.s.w f12, t1             # integer load-use into an FP instruction -> 12.0
    fmv.x.w t1, f12
    li   t2, 0x41400000
    bne  t1, t2, fail

    li   a0, 32
    fmul.s f13, f12, f12         # 144.0
    fsw  f13, 8(s0)              # store an FP result straight away
    lw   t1, 8(s0)
    li   t2, 0x43100000
    bne  t1, t2, fail

    li   a0, 33
    flw  f14, 0(s0)              # 1.5
    fmadd.s f15, f1, f2, f14     # load-use on rs3 -> 1.5*2.25 + 1.5 = 4.875
    fmv.x.w t1, f15
    li   t2, 0x409C0000
    bne  t1, t2, fail

    li   a0, 34
    fadd.s f16, f1, f1           # 3.0
    fadd.s f16, f16, f1          # 4.5  (back-to-back dependent FP ops)
    fadd.s f16, f16, f1          # 6.0
    li   t0, 0x40C00000          # 6.0
    fmv.w.x f17, t0
    feq.s t1, f16, f17
    beqz t1, fail                # FP compare feeding a branch

    li   a0, 0x600D              # all passed
end:
    j    end

fail:
    j    fail                    # a0 = number of the check that failed
