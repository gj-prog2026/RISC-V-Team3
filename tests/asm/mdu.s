# RV32M (multiply/divide) on the pipelined CPU, self-checking.
# Each check puts its number in a0 and jumps to fail if the result is wrong,
# so a failing run ends with a0 = the number of the failed check.
# If everything passes, a0 = 0x600D.
# EXPECT 0x600D

.text
.globl main
main:
    # ---- 1-4: the four multiplies ----
    li   a0, 1
    li   t1, 7
    li   t2, -3
    mul  t0, t1, t2              # 7 * -3 = -21
    li   t3, -21
    bne  t0, t3, fail

    li   a0, 2
    li   t1, 0x80000000
    mulh t0, t1, t1              # (-2^31)^2 = 2^62, high word 0x40000000
    li   t3, 0x40000000
    bne  t0, t3, fail

    li   a0, 3
    li   t1, -1
    mulhsu t0, t1, t1            # -1 (signed) * 0xFFFFFFFF (unsigned), high word all ones
    li   t3, -1
    bne  t0, t3, fail

    li   a0, 4
    mulhu t0, t1, t1             # 0xFFFFFFFF * 0xFFFFFFFF (unsigned), high word 0xFFFFFFFE
    li   t3, 0xFFFFFFFE
    bne  t0, t3, fail

    # ---- 5-8: the four divides ----
    li   a0, 5
    li   t1, -20
    li   t2, 3
    div  t0, t1, t2              # -20 / 3 = -6 (rounds towards zero)
    li   t3, -6
    bne  t0, t3, fail

    li   a0, 6
    li   t1, 0xFFFFFFF0
    divu t0, t1, t2              # 0xFFFFFFF0 / 3 = 0x55555550
    li   t3, 0x55555550
    bne  t0, t3, fail

    li   a0, 7
    li   t1, -20
    rem  t0, t1, t2              # -20 % 3 = -2 (sign of the dividend)
    li   t3, -2
    bne  t0, t3, fail

    li   a0, 8
    li   t1, 20
    li   t2, 6
    remu t0, t1, t2              # 20 % 6 = 2
    li   t3, 2
    bne  t0, t3, fail

    # ---- 9-13: special cases from the RISC-V spec ----
    li   a0, 9
    li   t1, 17
    div  t0, t1, zero            # divide by zero -> -1
    li   t3, -1
    bne  t0, t3, fail

    li   a0, 10
    rem  t0, t1, zero            # remainder by zero -> the dividend
    bne  t0, t1, fail

    li   a0, 11
    divu t0, t1, zero            # unsigned divide by zero -> 0xFFFFFFFF
    li   t3, -1
    bne  t0, t3, fail

    li   a0, 12
    li   t1, 0x80000000
    li   t2, -1
    div  t0, t1, t2              # overflow: -2^31 / -1 -> -2^31
    bne  t0, t1, fail

    li   a0, 13
    rem  t0, t1, t2              # overflow: remainder 0
    bne  t0, zero, fail

    # ---- 14-18: the MDU inside the pipeline ----
    li   a0, 14
    li   t1, 0x12345678
    li   t2, 0x9ABCDEF0          # operands come straight from the previous instructions (forwarding)
    mul  t0, t1, t2
    addi t4, t0, 1               # uses the mul result in the very next instruction
    li   t3, 0x242D2081
    bne  t4, t3, fail

    li   a0, 15
    mulh t0, t1, t2
    mulhu t5, t1, t2             # two MDU instructions back to back
    li   t3, 0xF8CC93D6
    bne  t0, t3, fail
    li   t3, 0x0B00EA4E
    bne  t5, t3, fail

    li   a0, 16
    li   t1, 100
    li   t2, 7
    mul  t0, t1, t2              # 700
    divu t0, t0, t2              # a divide that needs the mul result straight away -> 100
    bne  t0, t1, fail

    li   a0, 17
    li   s0, 0x100
    li   t1, 12
    sw   t1, 0(s0)
    lw   t2, 0(s0)
    mul  t0, t2, t2              # load-use stall into a multiply -> 144
    sw   t0, 4(s0)               # store the mul result straight away
    lw   t3, 4(s0)
    li   t4, 144
    bne  t3, t4, fail

    li   a0, 18
    li   t1, 9
    mul  t0, t1, t1              # 81
    li   t3, 81
    beq  t0, t3, ok18            # mul result into a branch
    j    fail
ok18:

    li   a0, 0x600D              # all passed
end:
    j    end

fail:
    j    fail                    # a0 = number of the check that failed
