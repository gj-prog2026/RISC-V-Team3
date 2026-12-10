# F1 lights for the DE10-Lite board (CPU at 12.5 MHz): tests/asm/f1.s with a slower delay
# Built by ./build.sh programs/f1_board.s --program
.equ DELAY, 6000000          # 2 cycles per delay loop at 12.5 MHz, so about 1 s per light

# F1 starting lights, running as a program on the CPU.
# a0[7:0] drives the 8 lights (the Vbuddy LED bar)
#
# 1. the lights come on one at a time, with a fixed delay between each
# 2. once all 8 are on, wait a random time (7-bit LFSR, like lfsr_7.sv in Lab 3)
# 3. all lights go out together, then after a pause the sequence starts again
#
# The sequence starts automatically after reset, so
# the trigger input isn't used yet.
#
# DELAY sets the speed. It can be changed when assembling, e.g.
#   riscv64-unknown-elf-as --defsym DELAY=10 ...   (fast, for simulation tests)

.ifndef DELAY
.equ DELAY, 300000        
.endif
.equ RAND_UNIT, DELAY/32 + 1    # one step of the random wait (never 0)

.text
.globl main
main:
    li      s0, 0xFF            # pattern with all 8 lights on
    li      s1, 1               # LFSR state, must not start at 0

sequence:
    li      a0, 0               # all lights off

lights:                         # turn the lights on one at a time
    slli    t0, a0, 1           
    ori     a0, t0, 1          
    li      a1, DELAY
    jal     ra, delay
    bne     a0, s0, lights


    srli    t0, s1, 6           # bit 6
    srli    t1, s1, 2           # bit 2
    xor     t0, t0, t1
    andi    t0, t0, 1           # feedback bit
    slli    s1, s1, 1
    or      s1, s1, t0
    andi    s1, s1, 0x7F        # keep 7 bits, value 1 to 127

    mv      s2, s1              # random wait = s1 x RAND_UNIT
random_wait:
    li      a1, RAND_UNIT
    jal     ra, delay
    addi    s2, s2, -1
    bne     s2, zero, random_wait

    li      a0, 0               # lights out

    li      a1, DELAY*8         # pause with the lights off, then go again
    jal     ra, delay
    j       sequence

delay:                          # wait for a1 loop iterations
    addi    a1, a1, -1
    bne     a1, zero, delay
    ret
