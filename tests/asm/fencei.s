# zifencei test: write code into ram with sw, fence.i, then run it
# a0 = 0xF1 if every part passes, 0xBADn if part n fails
# runs from the boot rom, fetch reads ram for any PC outside 0xBFC00xxx
.text
.globl main
main:
    # part 1: build a routine in ram, fence.i, call it
    li      s0, 0x2000
    li      t0, 0x10000513      # addi a0, zero, 0x100
    sw      t0, 0(s0)
    li      t0, 0x00008067      # ret
    sw      t0, 4(s0)
    fence.i
    jalr    ra, 0(s0)
    li      t1, 0x100
    bne     a0, t1, fail1

    # part 2: overwrite code that already ran, fence.i, call it again
    li      t0, 0x02050513      # addi a0, a0, 0x20
    sw      t0, 0(s0)
    fence.i
    jalr    ra, 0(s0)
    li      t1, 0x120
    bne     a0, t1, fail2

    # part 3: code that rewrites the instr right after its own fence.i
    # 0x3008 is already fetched when the sw writes it, fence.i must refetch it
    li      s2, 0x3000
    li      t0, 0x00692423      # sw t1, 8(s2)
    sw      t0, 0(s2)
    li      t0, 0x0000100F      # fence.i
    sw      t0, 4(s2)
    li      t0, 0x00150513      # addi a0, a0, 1   old, must not run
    sw      t0, 8(s2)
    li      t0, 0x00008067      # ret
    sw      t0, 12(s2)
    fence.i
    li      t1, 0x00450513      # addi a0, a0, 4   new, written by the routine
    jalr    ra, 0(s2)
    li      t1, 0x124           # 0x121 means the old instr ran
    bne     a0, t1, fail3

    li      a0, 0xF1
done:
    j       done

fail1:
    li      a0, 0xBAD1
    j       fail1
fail2:
    li      a0, 0xBAD2
    j       fail2
fail3:
    li      a0, 0xBAD3
    j       fail3
    