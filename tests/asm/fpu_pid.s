# PID control loop on the FPU (RV32F), self-checking.
#
# A discrete PID controller drives a simulated plant made of two first-order lags
# (tau = 0.5 s each, sample time dt = 0.1 s), all in single-precision float:
#
#   e   = sp - y                              fsub.s
#   I   = clamp(I + Ki*dt*e, -300, 300)        fmadd.s, fmax.s, fmin.s  (anti-windup)
#   u   = Kp*e + I - (Kd/dt)*(y - y_prev)      fmadd.s, fnmsub.s        (derivative on measurement)
#   u   = clamp(u, 0, 400)                     fmax.s, fmin.s           (actuator limit)
#   x1 += a*(u  - x1)                          fsub.s, fmadd.s          (plant lag 1, a = dt/tau)
#   y  += a*(x1 - y)                           fsub.s, fmadd.s          (plant lag 2)
#
# Gains: Kp = 4, Ki = 3, Kd = 0.5. a, Ki*dt and Kd/dt are worked out once at the
# start with fdiv.s / fmul.s. Setpoint is 200 for steps 0..149, then 60 for steps 150..299.
#
# Every step:  a0 = round(clamp(y, 0, 255))   (fcvt.w.s), so Vbuddy plot mode draws the
#              step response, and y is stored as a float at 0x1000 + 4*k (fsw) for the waves.
#
# At the end the program checks its own run against a C float model (fmaf for fmadd):
#   check 1: a0 = 0x101 if the output at step 149 is not 200 (settled on the first setpoint)
#   check 2: a0 = 0x102 if the peak output is not 215          (overshoot, ~7.5 %)
#   check 3: a0 = 0x103 if the final y is not 0x426FFEA3 (59.99867), bit-for-bit
# If everything passes, a0 = 0x600D.
# EXPECT 0x600D

.text
.globl main
main:
    li      t0, 0x2000              # mstatus.FS = initial: FP instructions are allowed
    csrs    mstatus, t0
    fsrmi   0                       # frm = round to nearest, ties to even

    # ---- constants (IEEE-754 bit patterns, li + fmv.w.x) ----
    li      t0, 0x40800000          # Kp = 4.0
    fmv.w.x fs0, t0
    li      t0, 0x40400000          # Ki = 3.0
    fmv.w.x ft0, t0
    li      t0, 0x3F000000          # Kd = 0.5   (also tau = 0.5)
    fmv.w.x ft1, t0
    li      t0, 0x3DCCCCCD          # dt = 0.1
    fmv.w.x ft2, t0
    fmul.s  fs1, ft0, ft2           # Ki*dt
    fdiv.s  fs2, ft1, ft2           # Kd/dt
    fdiv.s  fs3, ft2, ft1           # a = dt/tau

    fmv.w.x fs4, zero               # 0.0   (u min, display min)
    li      t0, 0x43C80000          # 400.0 (u max)
    fmv.w.x fs5, t0
    li      t0, 0x43960000          # 300.0 (integral limit)
    fmv.w.x fs7, t0
    fneg.s  fs6, fs7                # -300.0
    li      t0, 0x437F0000          # 255.0 (display max)
    fmv.w.x fs8, t0
    li      t0, 0x43480000          # setpoint 200.0
    fmv.w.x fs9, t0
    li      t0, 0x42700000          # second setpoint 60.0
    fmv.w.x fs10, t0

    # ---- state: x1, y, y_prev, I all start at 0.0 ----
    fmv.w.x fa0, zero               # x1
    fmv.w.x fa1, zero               # y
    fmv.w.x fa2, zero               # y_prev
    fmv.w.x fa3, zero               # I

    li      s0, 0                   # k
    li      s1, 300                 # number of steps
    li      s2, 150                 # step where the setpoint changes
    li      s3, 0                   # peak output
    li      s4, 0x1000              # y log pointer
    li      s5, 149                 # step where check 1 samples the output
    li      s6, 0                   # output at step 149

loop:
    bne     s0, s2, 1f
    fmv.s   fs9, fs10               # k == 150: setpoint -> 60.0
1:
    # ---- PID ----
    fsub.s  ft0, fs9, fa1           # e = sp - y
    fmadd.s fa3, fs1, ft0, fa3      # I += Ki*dt*e
    fmax.s  fa3, fa3, fs6           # anti-windup clamp
    fmin.s  fa3, fa3, fs7
    fsub.s  ft1, fa1, fa2           # dy = y - y_prev
    fmadd.s ft2, fs0, ft0, fa3      # u = Kp*e + I
    fnmsub.s ft2, fs2, ft1, ft2     # u -= (Kd/dt)*dy
    fmax.s  ft2, ft2, fs4           # actuator limit 0..400
    fmin.s  ft2, ft2, fs5
    fmv.s   fa2, fa1                # y_prev = y

    # ---- plant ----
    fsub.s  ft3, ft2, fa0           # x1 += a*(u - x1)
    fmadd.s fa0, fs3, ft3, fa0
    fsub.s  ft3, fa0, fa1           # y += a*(x1 - y)
    fmadd.s fa1, fs3, ft3, fa1

    # ---- output ----
    fsw     fa1, 0(s4)              # log y
    addi    s4, s4, 4
    fmax.s  ft3, fa1, fs4           # clamp to 0..255 for the display
    fmin.s  ft3, ft3, fs8
    fcvt.w.s a0, ft3                # a0 = round(y): Vbuddy shows / plots it
    bge     s3, a0, 2f
    mv      s3, a0                  # new peak
2:
    bne     s0, s5, 3f
    mv      s6, a0                  # output at step 149
3:
    addi    s0, s0, 1
    blt     s0, s1, loop

    # ---- self-check ----
    li      a0, 0x101
    li      t1, 200
    bne     s6, t1, fail
    li      a0, 0x102
    li      t1, 215
    bne     s3, t1, fail
    li      a0, 0x103
    fmv.x.w t1, fa1
    li      t2, 0x426FFEA3
    bne     t1, t2, fail

    li      a0, 0x600D              # all passed
end:
    j       end

fail:
    j       fail                    # a0 = number of the check that failed
