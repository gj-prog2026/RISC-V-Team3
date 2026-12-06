# board C bring-up: LEDs follow the switches, HEX5..4 = ADXL345 device ID (expect E5),
# HEX3..0 = a counter. Runs from the boot rom only, no RAM needed.
.equ SPI,  0x10001000           # +0x0 tx, +0x4 rx, +0x8 status (1 = busy), +0xC cs (1 = selected)
.equ GPIO, 0x10002000           # +0x0 LEDs, +0x4 switches, +0x8 keys
.equ SEG7, 0x10003000           # +0x0 value, 6 hex digits

.text
.globl main
main:
    li      s0, SPI
    li      s1, GPIO
    li      s2, SEG7

    # put the ADXL345 in 4-wire SPI mode: write DATA_FORMAT (0x31) = 0x00
    li      t0, 1
    sw      t0, 0xC(s0)         # cs on
    li      t0, 0x31            # write (bit 7 = 0), register 0x31
    sw      t0, 0x0(s0)
5:  lw      t1, 0x8(s0)
    bnez    t1, 5b
    sw      zero, 0x0(s0)       # value 0x00: 4-wire, +/-2 g, right-justified
6:  lw      t1, 0x8(s0)
    bnez    t1, 6b
    sw      zero, 0xC(s0)       # cs off: the write takes effect

    # read the ADXL345 DEVID register (0x00): command 0x80 = read, register 0
    li      t0, 1
    sw      t0, 0xC(s0)         # cs on (pin goes low)
    li      t0, 0x80
    sw      t0, 0x0(s0)         # send the command byte
1:  lw      t1, 0x8(s0)
    bnez    t1, 1b              # wait while busy
    sw      zero, 0x0(s0)       # dummy byte: clocks the answer out of the sensor
2:  lw      t1, 0x8(s0)
    bnez    t1, 2b
    lw      s3, 0x4(s0)         # rx = device ID
    sw      zero, 0xC(s0)       # cs off
    slli    s3, s3, 16          # put it on HEX5..HEX4

    li      s4, 0               # counter for HEX3..HEX0
loop:
    lw      t0, 0x4(s1)         # switches
    sw      t0, 0x0(s1)         # -> LEDs
    or      t1, s3, s4
    sw      t1, 0x0(s2)         # -> 7-segment
    addi    s4, s4, 1
    li      t2, 0xFFFF
    and     s4, s4, t2
    li      t3, 1250000         # delay, a few tenths of a second at 12.5 MHz
3:  addi    t3, t3, -1
    bnez    t3, 3b
    j       loop