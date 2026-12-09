# board C: accelerometer over UART. Prints "ID=E5" once, then "X=+0012 Y=-0005 Z=+0256"
# about 4 times a second (raw counts, +/-2 g, 10-bit: 256 counts = 1 g). 115200 8N1.
# 7-seg: HEX5..4 = device ID, HEX3..0 = raw Z.
.equ UART, 0x10000000           # +0x00 THR/DLL, +0x04 DLM, +0x0C LCR, +0x14 LSR
.equ SPI,  0x10001000           # +0x0 tx, +0x4 rx, +0x8 status (1 = busy), +0xC cs
.equ SEG7, 0x10003000

.macro PUTC ch
    li      a1, \ch
    jal     ra, putc
.endm

.text
.globl main
main:
    li      s0, UART
    li      s1, SPI
    li      s2, SEG7

    li      t0, 0x83
    sw      t0, 0x0C(s0)        # LCR: DLAB = 1, 8N1
    li      t0, 7
    sw      t0, 0x00(s0)        # DLL = 7 (12.5 MHz / 16 / 7)
    sw      zero, 0x04(s0)      # DLM = 0
    li      t0, 0x03
    sw      t0, 0x0C(s0)        # LCR: DLAB = 0, 8N1

    li      t0, 1               # DATA_FORMAT (0x31) = 0x00: 4-wire SPI, +/-2 g, 10-bit
    sw      t0, 0xC(s1)
    li      a1, 0x31
    jal     ra, spi_byte
    li      a1, 0x00
    jal     ra, spi_byte
    sw      zero, 0xC(s1)

    li      t0, 1               # POWER_CTL (0x2D) = 0x08: start measuring
    sw      t0, 0xC(s1)
    li      a1, 0x2D
    jal     ra, spi_byte
    li      a1, 0x08
    jal     ra, spi_byte
    sw      zero, 0xC(s1)

    li      t0, 1               # DEVID (0x00), read
    sw      t0, 0xC(s1)
    li      a1, 0x80
    jal     ra, spi_byte
    li      a1, 0
    jal     ra, spi_byte
    mv      s3, a0
    sw      zero, 0xC(s1)

    PUTC    'I'
    PUTC    'D'
    PUTC    '='
    mv      a2, s3
    jal     t6, phex2
    PUTC    '\r'
    PUTC    '\n'

loop:
    li      t0, 1               # read 6 bytes from DATAX0 (0x32): 0x80 read + 0x40 multi-byte
    sw      t0, 0xC(s1)
    li      a1, 0xF2
    jal     ra, spi_byte
    li      a1, 0
    jal     ra, spi_byte        # X0
    mv      s4, a0
    jal     ra, spi_byte        # X1
    slli    a0, a0, 8
    or      s4, s4, a0
    jal     ra, spi_byte        # Y0
    mv      s5, a0
    jal     ra, spi_byte        # Y1
    slli    a0, a0, 8
    or      s5, s5, a0
    jal     ra, spi_byte        # Z0
    mv      s6, a0
    jal     ra, spi_byte        # Z1
    slli    a0, a0, 8
    or      s6, s6, a0
    sw      zero, 0xC(s1)

    slli    s4, s4, 16          # sign-extend the 16-bit readings
    srai    s4, s4, 16
    slli    s5, s5, 16
    srai    s5, s5, 16
    slli    s6, s6, 16
    srai    s6, s6, 16

    li      t0, 0xFFFF          # 7-seg: ID on HEX5..4, raw Z on HEX3..0
    and     t0, s6, t0
    slli    t1, s3, 16
    or      t0, t0, t1
    sw      t0, 0(s2)

    PUTC    'X'
    PUTC    '='
    mv      a2, s4
    jal     t6, pdec
    PUTC    ' '
    PUTC    'Y'
    PUTC    '='
    mv      a2, s5
    jal     t6, pdec
    PUTC    ' '
    PUTC    'Z'
    PUTC    '='
    mv      a2, s6
    jal     t6, pdec
    PUTC    '\r'
    PUTC    '\n'

    li      t3, 1000000         # about a quarter of a second
1:  addi    t3, t3, -1
    bnez    t3, 1b
    j       loop

spi_byte:                       # send a1, wait, return the received byte in a0
    sw      a1, 0x0(s1)
1:  lw      t1, 0x8(s1)
    bnez    t1, 1b
    lw      a0, 0x4(s1)
    ret

pdec:                           # print a2 as sign + 4 decimal digits (call with jal t6)
    li      a1, '+'
    bgez    a2, 1f
    li      a1, '-'
    neg     a2, a2
1:  jal     ra, putc
    li      a3, 1000
2:  divu    a1, a2, a3
    remu    a2, a2, a3
    addi    a1, a1, '0'
    jal     ra, putc
    li      t0, 10
    divu    a3, a3, t0
    bnez    a3, 2b
    jr      t6

phex2:                          # print a2[7:0] as two hex digits (call with jal t6)
    srli    a1, a2, 4
    andi    a1, a1, 0xF
    jal     ra, hexc
    andi    a1, a2, 0xF
    jal     ra, hexc
    jr      t6

hexc:                           # a1 = 0..15 -> hex character, then falls into putc
    li      t1, 10
    blt     a1, t1, 1f
    addi    a1, a1, 7
1:  addi    a1, a1, '0'
putc:                           # wait for LSR.THRE, then send a1
    lw      t1, 0x14(s0)
    andi    t1, t1, 0x20
    beqz    t1, putc
    sw      a1, 0x00(s0)

    # busy-wait loop is added to prevent bytes from going out back to back -> prevent overruning board B
    # besides need to account for time taken for board B to receive a byte - if too many bytes sent
    # at very close consecutive time, board B may not be able to process every byte
    li      t3, 41600            # chosen such that the total cycles taken by loop is approx 12500 -> around 1ms in time
2:  addi    t3, t3, -1
    bne     t3, zero, 2b        # the 2"b" means "the nearest 2: going `b`ackwards"
    ret