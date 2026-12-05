# Branch prediction, self-checking.
# The predictor guesses the next PC in Fetch and Execute corrects it if the guess was wrong.
# These checks make sure every kind of control flow still gives the right answer, including
# when the predictor is wrong, and that wrongly-fetched instructions never take effect.
# Each check puts its number in a0 and jumps to fail if the result is wrong.
# If everything passes, a0 = 0x600D.
# EXPECT 0x600D

.text
.globl main
main:
    li      t0, 0x2000              # mstatus.FS = initial: FP instructions are allowed (privilege)
    csrs    mstatus, t0
    li      t0, 0
    li   s0, 0x100               # data memory scratch area

    # ---- 1: simple loop (taken many times, then not taken once) ----
    li   a0, 1
    li   t0, 0
    li   t1, 20
loop1:
    addi t0, t0, 1
    bne  t0, t1, loop1
    li   t2, 20
    bne  t0, t2, fail

    # ---- 2: alternating taken / not taken inside a loop ----
    li   a0, 2
    li   t0, 0                   # counter
    li   t3, 0                   # number of odd iterations
    li   t1, 16
loop2:
    andi t2, t0, 1
    beqz t2, even2               # taken, not taken, taken, ...
    addi t3, t3, 1
even2:
    addi t0, t0, 1
    blt  t0, t1, loop2
    li   t2, 8
    bne  t3, t2, fail

    # ---- 3: nested loops ----
    li   a0, 3
    li   t3, 0
    li   t0, 0
outer3:
    li   t1, 0
inner3:
    addi t3, t3, 1
    addi t1, t1, 1
    li   t2, 3
    blt  t1, t2, inner3
    addi t0, t0, 1
    li   t2, 4
    blt  t0, t2, outer3
    li   t2, 12
    bne  t3, t2, fail

    # ---- 4: function called from two places (ret goes to different addresses) ----
    li   a0, 4
    li   t3, 0
    jal  ra, func4               # t3 = 5
    jal  ra, func4               # t3 = 10
    li   t2, 10
    bne  t3, t2, fail
    j    after4
func4:
    addi t3, t3, 5
    ret
after4:

    # ---- 5: wrong-path instructions must have no effect ----
    # The first time round, the predictor has never seen this branch, so it guesses
    # "not taken" and fetches the store, mul and fadd. They must all be thrown away.
    li   a0, 5
    li   t0, 0x11
    sw   t0, 0(s0)
    li   t4, 7
    li   t5, 1
    beq  t5, t5, skip5           # always taken
    sw   zero, 0(s0)             # wrong path: must not change memory
    mul  t4, t4, t4              # wrong path: must not change t4
    .word 0x0010f0d3             # fadd.s f1, f1, f1 (raw word, assembles on every branch). Wrong path: must not reach the FPU
skip5:
    lw   t1, 0(s0)
    li   t2, 0x11
    bne  t1, t2, fail
    li   t2, 7
    bne  t4, t2, fail

    # ---- 6: branch on a value that was just loaded (load-use + branch) ----
    li   a0, 6
    li   t0, 3
    sw   t0, 4(s0)
    li   t3, 0
loop6:
    lw   t1, 4(s0)
    addi t1, t1, -1
    sw   t1, 4(s0)
    addi t3, t3, 1
    bnez t1, loop6
    li   t2, 3
    bne  t3, t2, fail

    # ---- 7: branch on a multiply result (pipeline held while the branch waits) ----
    li   a0, 7
    li   t0, 0
    li   t3, 0
loop7:
    mul  t1, t0, t0
    li   t2, 16
    addi t0, t0, 1
    addi t3, t3, 1
    blt  t1, t2, loop7           # runs for t0 = 0..4
    li   t2, 5
    bne  t3, t2, fail

    # ---- 8: computed jump (jalr) to two different targets ----
    li   a0, 8
    li   t3, 0
    la   t0, tgt8a
    jalr ra, t0, 0
    la   t0, tgt8b
    jalr ra, t0, 0
    li   t2, 0x30
    bne  t3, t2, fail
    j    after8
tgt8a:
    addi t3, t3, 0x10
    ret
tgt8b:
    addi t3, t3, 0x20
    ret
after8:

    # ---- 9: a loop that changes direction halfway (predictor must re-learn) ----
    li   a0, 9
    li   t0, 0
    li   t3, 0
    li   t1, 24
loop9:
    li   t2, 12
    blt  t0, t2, low9            # taken 12 times, then not taken 12 times
    addi t3, t3, 2
    j    next9
low9:
    addi t3, t3, 1
next9:
    addi t0, t0, 1
    blt  t0, t1, loop9
    li   t2, 36                  # 12*1 + 12*2
    bne  t3, t2, fail

    li   a0, 0x600D              # all passed
end:
    j    end

fail:
    j    fail                    # a0 = number of the check that failed
