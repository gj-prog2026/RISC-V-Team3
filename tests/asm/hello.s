# hello world over the uart (rtl/uart, 16550 at 0x10000000), for the DE10-Lite (115200 baud, 8N1)
# prints a banner after reset (press KEY0 to print it again), then echoes back
# anything typed in the terminal. a0 = the last character received, so it shows
# on the LEDs and the HEX displays.
# The boot rom can only be fetched from, not loaded from, so each character of
# the banner is an li instead of a string in memory.
.equ UART, 0x10000000

.macro PUTC ch
    li      a1, \ch
    jal     ra, putc
.endm

.text
.globl main
main:
    li      s0, UART
    li      a0, 0
    PUTC    '\r'
    PUTC    '\n'
    PUTC    'H'
    PUTC    'e'
    PUTC    'l'
    PUTC    'l'
    PUTC    'o'
    PUTC    ' '
    PUTC    'f'
    PUTC    'r'
    PUTC    'o'
    PUTC    'm'
    PUTC    ' '
    PUTC    'T'
    PUTC    'e'
    PUTC    'a'
    PUTC    'm'
    PUTC    ' '
    PUTC    '3'
    PUTC    ' '
    PUTC    'R'
    PUTC    'I'
    PUTC    'S'
    PUTC    'C'
    PUTC    '-'
    PUTC    'V'
    PUTC    '!'
    PUTC    '\r'
    PUTC    '\n'

echo:                               # wait for a key, send it back
    lw      t0, 0x14(s0)            # LSR
    andi    t0, t0, 1               # DR
    beqz    t0, echo
    lw      a1, 0x00(s0)            # RBR
    mv      a0, a1
    jal     ra, putc
    li      t1, '\r'                # Enter sends \r, add \n so the cursor moves down
    bne     a1, t1, echo
    PUTC    '\n'
    j       echo

putc:                               # wait for THRE, then write THR
    lw      t0, 0x14(s0)
    andi    t0, t0, 0x20
    beqz    t0, putc
    sw      a1, 0x00(s0)
    ret
