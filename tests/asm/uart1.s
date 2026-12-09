# uart self-check, run with uart_rx tied to uart_tx (tests/tb/uart/top_uart_loop.sv)
# every byte sent comes back on rx, so this checks transmit, receive and the status bits
# through the cpu's load/store path. registers are 4 bytes apart (lw/sw), see dev_log/UART
# a0 = 0x600D if everything passes, 0xBADn if part n fails
.equ UART1, 0x10001000
.equ UART0, 0x10000000
.text
.globl main
main:
    li      s0, UART1
    li      s2, UART0   #load base register value to a free reg

    # divisor = 1 so a bit is 16 cycles and the test is short (reset value 27 = 115200 baud at 50 MHz)
    li      t0, 0x80
    sw      t0, 0x0C(s0)            # LCR: DLAB = 1
    li      t0, 1
    sw      t0, 0x00(s0)            # DLL
    sw      zero, 0x04(s0)          # DLM
    li      t0, 0x03
    sw      t0, 0x0C(s0)            # LCR: 8N1, DLAB = 0

    # part 1: after reset THR is empty and nothing has been received
    lw      t0, 0x14(s0)               # LSR
    li      t1, 0x60                # TEMT | THRE, DR = 0
    bne     t0, t1, fail1

    # part 2: send "Hi\n", read each byte back
    li      a1, 'H'
    jal     ra, echo
    li      a1, 'i'
    jal     ra, echo
    li      a1, '\n'
    jal     ra, echo

    # part 3: a byte with the top bit set comes back unchanged, and reading RBR clears DR
    li      a1, 0xA5
    jal     ra, putc
    jal     ra, waitrx
    lw      t0, 0x00(s0)
    li      t1, 0xA5
    bne     t0, t1, fail3
    lw      t0, 0x14(s0)
    andi    t0, t0, 1               # DR must be clear after reading RBR
    bnez    t0, fail3

    # part 4: scratch register reads back what was written
    li      t0, 0x5A
    sw      t0, 0x1C(s0)
    lw      t1, 0x1C(s0)
    bne     t0, t1, fail4

    

    # part 5: write to registers in UART1 but not in UART0 (note: s_ saved reg; t_ temporary reg)
    # read format: lw     rd, offset(base)  -> rd = word at addr: base + offset
    # write format: sw    rs, offset(base)  -> store word (rs) into register with addr: base + offset
    lw        t1, 0x1C(s2)
    bne       t1, zero, fail5   # bne compare two registers 
    lw        t2, 0x0C(s2)    # LCR reg value in UART0
    bne       t2, zero, fail5

    li      a0, 0x600D      # how computer outputs pass
    j       done

echo:                               # send a1, wait for it on rx, compare
    mv      s1, ra
    jal     ra, putc
    jal     ra, waitrx
    lw      t0, 0x00(s0)
    bne     t0, a1, fail2
    mv      ra, s1
    ret

putc:                               # wait for THRE, then write THR
    lw      t0, 0x14(s0)
    andi    t0, t0, 0x20
    beqz    t0, putc
    sw      a1, 0x00(s0)
    ret

waitrx:                             # wait for DR
    lw      t0, 0x14(s0)
    andi    t0, t0, 1
    beqz    t0, waitrx
    ret

fail1:
    li      a0, 0xBAD1
    j       done
fail2:
    li      a0, 0xBAD2
    j       done
fail3:
    li      a0, 0xBAD3
    j       done
fail4:
    li      a0, 0xBAD4
    j done

fail5:
    li      a0, 0xBAD5
done:
    j       done
