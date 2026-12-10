# Tiny command monitor for the DE10-Lite, runs from the boot rom (no RAM needed).
# Talk to it from PuTTY (115200 8N1). Everything you type is echoed back.
#
#   h                 help, lists the commands
#   r <addr>          read the 32-bit word at addr (hex), also shown on the LEDs/HEX
#   w <addr> <value>  write value to addr (both hex)
#   l <value>         show value on the LEDs and HEX displays (a0)
#   c                 cycle counter (mcycle CSR)
#   t                 timer (CLINT mtime at 0x0200BFF8)
# Numbers are hex, ended by a space or Enter, e.g.  r 0200bff8 <Enter>
#
# The boot rom can only be fetched from, not loaded from, so text is built with li.
# No stack: each routine has its own link register
#   putc: t6   getc: t5 (calls putc)   crlf: t5   gethex, puthex: s11
.equ UART, 0x10000000

.macro PUTC ch
    li      a1, \ch
    jal     t6, putc
.endm

.text
.globl main
main:
    li      s0, UART
    li      t0, 0x83
    sw      t0, 0x0C(s0)        # LCR, DLAB = 1 to reach the divisor
    li      t0, 7
    sw      t0, 0x00(s0)        # DLL = 7, 12.5 MHz / (16 x 7) = 111600 baud
    sw      zero, 0x04(s0)      # DLM = 0
    li      t0, 0x03
    sw      t0, 0x0C(s0)        # LCR, DLAB = 0, 8N1
    li      a0, 0
    jal     t5, crlf
    PUTC    'R'
    PUTC    'V'
    PUTC    '3'
    PUTC    '2'

prompt:
    jal     t5, crlf
    PUTC    '>'
    PUTC    ' '
    jal     t5, getc            # command letter
    li      t0, 'r'
    beq     a1, t0, cmd_r
    li      t0, 'w'
    beq     a1, t0, cmd_w
    li      t0, 'l'
    beq     a1, t0, cmd_l
    li      t0, 'c'
    beq     a1, t0, cmd_c
    li      t0, 't'
    beq     a1, t0, cmd_t
    li      t0, 'h'
    bne     a1, t0, prompt      # anything else: new prompt

cmd_h:                          # "r w l c t"
    jal     t5, crlf
    PUTC    'r'
    PUTC    ' '
    PUTC    'w'
    PUTC    ' '
    PUTC    'l'
    PUTC    ' '
    PUTC    'c'
    PUTC    ' '
    PUTC    't'
    j       prompt

cmd_r:
    jal     s11, gethex
    lw      a2, 0(s2)
    mv      a0, a2              # also on the LEDs
    j       show

cmd_w:
    jal     s11, gethex
    mv      s4, s2              # address
    jal     s11, gethex
    sw      s2, 0(s4)
    j       prompt

cmd_l:
    jal     s11, gethex
    mv      a0, s2
    j       prompt

cmd_c:
    csrr    a2, mcycle
    j       show

cmd_t:
    li      t0, 0x0200BFF8
    lw      a2, 0(t0)

show:                           # new line, then a2 as 8 hex digits
    jal     t5, crlf
    jal     s11, puthex
    j       prompt

# ---- routines ----
gethex:                         # read a hex number into s2, ends with space or Enter
    li      s2, 0
    li      s5, 0               # digits so far
gh_next:
    jal     t5, getc
    li      t0, ' '
    beq     a1, t0, gh_space
    li      t0, '\r'
    beq     a1, t0, gh_done
    addi    t1, a1, -'0'        # '0'..'9'
    li      t0, 10
    bltu    t1, t0, gh_digit
    ori     t1, a1, 0x20        # 'A'..'F' -> 'a'..'f'
    addi    t1, t1, -'a'+10
    li      t0, 16
    bltu    t1, t0, gh_digit
    j       gh_next             # ignore anything else
gh_digit:
    slli    s2, s2, 4
    or      s2, s2, t1
    addi    s5, s5, 1
    j       gh_next
gh_space:
    beqz    s5, gh_next         # skip spaces before the number
gh_done:
    jr      s11

puthex:                         # print a2 as 8 hex digits
    li      s5, 8
ph_next:
    srli    a1, a2, 28
    addi    a1, a1, '0'
    li      t0, '9'
    ble     a1, t0, ph_out
    addi    a1, a1, 'a'-'9'-1
ph_out:
    jal     t6, putc
    slli    a2, a2, 4
    addi    s5, s5, -1
    bnez    s5, ph_next
    jr      s11

crlf:
    PUTC    '\r'
    PUTC    '\n'
    jr      t5

getc:                           # wait for a byte (LSR.DR), read RBR, echo it
    lw      t4, 0x14(s0)
    andi    t4, t4, 1
    beqz    t4, getc
    lw      a1, 0x00(s0)
    andi    a1, a1, 0xFF
    jal     t6, putc
    jr      t5

putc:                           # wait for THRE, then write THR
    lw      t4, 0x14(s0)
    andi    t4, t4, 0x20
    beqz    t4, putc
    sw      a1, 0x00(s0)
    jr      t6
