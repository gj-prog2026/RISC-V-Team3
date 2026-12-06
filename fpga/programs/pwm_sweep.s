# board C: servo test. Holds the servo at centre (1.5 ms) for about a second, then sweeps
# 1.0 ms -> 2.0 ms -> 1.0 ms forever. 7-seg = current DUTY in hex (30D4 = 1.0 ms, 493E = 1.5 ms, 61A8 = 2.0 ms).
# 12.5 MHz clock: PERIOD 250000 = 20 ms, 12500 cycles = 1.0 ms.
.equ PWM,  0x10005000           # +0x0 period, +0x4 duty, +0x8 enable
.equ SEG7, 0x10003000
.equ DMIN, 12500                # 1.0 ms
.equ DMID, 18750                # 1.5 ms
.equ DMAX, 25000                # 2.0 ms
.equ STEP, 250                  # 20 us per step: 50 steps each way

.text
.globl main
main:
    li      s0, PWM
    li      s1, SEG7
    li      t0, 250000
    sw      t0, 0x0(s0)         # PERIOD = 20 ms
    li      s3, DMID
    sw      s3, 0x4(s0)         # DUTY = centre
    sw      s3, 0(s1)
    li      t0, 1
    sw      t0, 0x8(s0)         # ENABLE
    li      a0, 40              # hold centre for 40 steps' time (about 1 s)
1:  jal     ra, delay
    addi    a0, a0, -1
    bnez    a0, 1b

    li      s4, DMIN
    li      s5, DMAX
    li      s6, STEP
    mv      s3, s4
up:
    sw      s3, 0x4(s0)         # new duty: takes effect from the next count
    sw      s3, 0(s1)
    jal     ra, delay
    add     s3, s3, s6
    bge     s5, s3, up          # while duty <= max
    mv      s3, s5
down:
    sw      s3, 0x4(s0)
    sw      s3, 0(s1)
    jal     ra, delay
    sub     s3, s3, s6
    bge     s3, s4, down        # while duty >= min
    mv      s3, s4
    j       up

delay:                          # about 25 ms: a little over one PWM period per step
    li      t3, 100000
2:  addi    t3, t3, -1
    bnez    t3, 2b
    ret