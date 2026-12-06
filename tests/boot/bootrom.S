# boot rom, runs from 0xBFC00000 after reset
# copies opensbi, kernel and dtb from flash into ram, then jumps to opensbi
# flash header: magic, sbi_len, kernel_len, dtb_len, then the 3 images
# lw can't read the rom, so constants are all li

.include "memmap.inc"
.text
.globl main
main:
    li      s0, FLASH_BASE
    lw      t0, 0(s0)           # check header magic
    li      t1, BOOT_MAGIC
    bne     t0, t1, bad_header

    addi    s1, s0, 16          # s1 = src pointer

    li      a3, SBI_LOAD        # opensbi
    lw      a4, 4(s0)
    jal     ra, copy
    li      a3, KERNEL_LOAD     # kernel
    lw      a4, 8(s0)
    jal     ra, copy
    li      a3, DTB_LOAD        # dtb
    lw      a4, 12(s0)
    jal     ra, copy

    li      a0, 0               # hartid, csrr a0, mhartid once we have csrs
    li      a1, DTB_LOAD        # a1 = dtb address
    fence.i
    li      t0, SBI_LOAD
    jalr    zero, 0(t0)         # go to opensbi

copy:                           # copy a4 bytes from s1 to a3, then check them
    mv      t2, s1
    mv      t3, a3
    mv      t4, a4
copy_loop:
    beq     a4, zero, check
    lw      t0, 0(s1)
    sw      t0, 0(a3)
    addi    s1, s1, 4
    addi    a3, a3, 4
    addi    a4, a4, -4
    j       copy_loop
check:
    beq     t4, zero, copy_done
    lw      t0, 0(t2)
    lw      t1, 0(t3)
    bne     t0, t1, bad_copy
    addi    t2, t2, 4
    addi    t3, t3, 4
    addi    t4, t4, -4
    j       check
copy_done:
    ret

bad_header:
    li      a0, 0xBAD1
    j       bad_header
bad_copy:
    li      a0, 0xBAD2
    j       bad_copy
