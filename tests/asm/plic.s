# plic: the uart's receive interrupt through Honglin's plic to MEIP, run with uart_rx tied to uart_tx
# (tests/tb/uart/top_uart_loop.sv, same as uart.s). source 1 = uart
# a0 = 0x600D if all pass, 0xBADn if check n fails
.equ UART,  0x10000000
.equ PLIC,  0x0C000000
.equ PEND,  0x0C001000              # pending bits
.equ ENM,   0x0C002000              # M enable bits
.equ THRM,  0x0C200000              # M threshold, claim/complete at +4
.text
.globl main
main:
    la      t0, trap
    csrw    mtvec, t0
    li      s0, UART
    li      s1, THRM
    li      s6, 0                   # interrupts taken

    # PMP entry 0: whole address space, RWX for S/U (same as OpenSBI)
    # allow S/U-modes to read/write/execute anywhere (since PMP by default blocks it)
    li      t0, -1
    csrw    pmpaddr0, t0
    li      t0, 0x1F       # A = NAPOT, X W R = 111
    csrw    pmpcfg0, t0

    # divisor 1 so a byte takes 160 cycles, 8N1, receive interrupt on
    li      t0, 0x80
    sw      t0, 0x0C(s0)
    li      t0, 1
    sw      t0, 0x00(s0)
    sw      zero, 0x04(s0)
    li      t0, 0x03
    sw      t0, 0x0C(s0)
    li      t0, 1
    sw      t0, 0x04(s0)            # IER: received data available

    # plic: source 1 priority 1, enabled for M, threshold 0
    li      t0, PLIC
    li      t1, 1
    sw      t1, 4(t0)
    li      t0, ENM
    li      t1, 2
    sw      t1, 0(t0)
    sw      zero, 0(s1)
    li      t0, 0x800               # MEIE
    csrw    mie, t0

    # 1: nothing pending yet, claim reads 0
    li      a0, 0xBAD1
    lw      t0, 4(s1)
    bnez    t0, fail

    # 2: a received byte interrupts, the handler claims source 1, reads the byte and completes
    csrsi   mstatus, 8              # MIE
    li      a1, 'Z'
    jal     ra, putc
    li      t2, 2000
wait2:
    bnez    s6, got2
    addi    t2, t2, -1
    bnez    t2, wait2
got2:
    csrci   mstatus, 8
    li      a0, 0xBAD2
    li      t1, 1
    bne     s6, t1, fail
    li      t1, 0x8000000B          # machine external interrupt
    bne     s2, t1, fail
    li      t1, 1                   # claim gave source 1
    bne     s3, t1, fail
    li      t1, 'Z'
    bne     s4, t1, fail

    # 3: after complete nothing is pending and claim reads 0 again
    li      a0, 0xBAD3
    li      t0, PEND
    lw      t1, 0(t0)
    bnez    t1, fail
    lw      t1, 4(s1)
    bnez    t1, fail

    # 4: threshold 1 masks priority 1: the byte arrives, is pending, but doesn't interrupt
    li      t0, 1
    sw      t0, 0(s1)
    csrsi   mstatus, 8
    li      a1, 0x42
    jal     ra, putc
waitrx:
    lw      t0, 0x14(s0)
    andi    t0, t0, 1
    beqz    t0, waitrx
    nop
    nop
    li      a0, 0xBAD4
    li      t1, 1
    bne     s6, t1, fail            # still only the one from part 2
    li      t0, PEND
    lw      t1, 0(t0)
    li      t0, 2
    bne     t1, t0, fail            # source 1 pending

    # 5: lowering the threshold lets it through
    sw      zero, 0(s1)
    nop
    nop
    nop
    nop
    csrci   mstatus, 8
    li      a0, 0xBAD5
    li      t1, 2
    bne     s6, t1, fail
    li      t1, 0x42
    bne     s4, t1, fail

    li      a0, 0x600D
fail:
    j       fail

putc:                               # wait for THRE, then write THR
    lw      t0, 0x14(s0)
    andi    t0, t0, 0x20
    beqz    t0, putc
    sw      a1, 0x00(s0)
    ret

trap:                               # claim, read the byte, complete
    csrr    s2, mcause
    lw      s3, 4(s1)
    lw      s4, 0x00(s0)
    sw      s3, 4(s1)
    addi    s6, s6, 1
    mret
