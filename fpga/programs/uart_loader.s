# UART boot loader for the DE10-Lite, runs from the 512-byte boot rom (no RAM of its own).
# Build:  ./build.sh programs/uart_loader.s --program      PC side: fpga/tools/uart_load.py
#
# 16550 at 0x10000000, 12.5 MHz / (16 x 7) = 111600 baud, 8N1.
# Every record is
#   cmd(1) addr(4) len(4) data(len) crc(4)          all little endian
#   cmd  'L' = load len bytes to addr, 'G' = go to addr (len = 0),
#        'B' = new baud divisor in addr (len = 0): 12.5 MHz / (16 x addr), the 'K' still goes at the old rate
#   crc  CRC-32 (zlib / binascii.crc32) of cmd, addr, len and data
# Answer: 'K' when the record is good (and written), 'N' when the crc is wrong,
# len is too big, or a byte didn't arrive within ~0.3 s. 'P' on its own is a ping, answered 'K'.
# Data goes to LOAD_BUF first and is copied to addr only after the crc passes,
# so a record with a corrupted address can't overwrite what is already loaded.
# 'G' waits for the 'K' to leave, does fence.i, then jumps to addr with
# a0 = mhartid, a1 = DTB_LOAD. The d-cache is write-through, so SDRAM is up to date.
# a0 is on the LEDs / HEX: the end address of the last record loaded.
#
# No stack: getb and flush link through t5, get32 and putc through t6.
# s0 uart, s1 crc, s2 crc polynomial, s3 cmd, s4 addr, s5 len, s6 buffer pointer, s7 count
.include "memmap.inc"

.equ TIMEOUT, 0x80000           # polls of LSR before a record is dropped (~0.3 s)

.text
.globl main
main:
    li      s0, UART_BASE
    li      t0, 0x83
    sw      t0, 0x0C(s0)        # LCR, DLAB = 1
    li      t0, 7
    sw      t0, 0x00(s0)        # DLL = 7, 111600 baud
    sw      zero, 0x04(s0)      # DLM = 0
    li      t0, 0x03
    sw      t0, 0x0C(s0)        # LCR, 8N1
    li      s2, 0xEDB88320      # reflected CRC-32 polynomial
    li      a0, 0x10AD          # "LOAD" on the HEX displays
    li      a1, 'L'             # 'L' once at reset, so PuTTY shows the loader is up
    jal     t6, putc

cmd:                            # wait for a command byte (no timeout here)
    li      s3, 0
    li      s1, -1              # crc starts at 0xFFFFFFFF
    jal     t5, getb
    mv      s3, a1
    li      t0, 'P'
    beq     a1, t0, ack         # ping
    li      t0, 'L'
    beq     a1, t0, rec
    li      t0, 'B'
    beq     a1, t0, rec
    li      t0, 'G'
    bne     a1, t0, cmd         # anything else is ignored

rec:
    jal     t6, get32
    mv      s4, a3              # addr
    jal     t6, get32
    mv      s5, a3              # len
    li      t0, LOAD_MAX+1
    bgeu    s5, t0, drain       # too long for the buffer
    li      s6, LOAD_BUF
    mv      s7, s5
rx_data:                        # data -> buffer
    beqz    s7, rx_crc
    jal     t5, getb
    sb      a1, 0(s6)
    addi    s6, s6, 1
    addi    s7, s7, -1
    j       rx_data
rx_crc:
    jal     t6, get32           # the crc bytes go through the crc as well:
    li      t0, 0xDEBB20E3      # a good record always leaves this residue
    bne     s1, t0, nak
    li      a1, 'K'
    li      t0, 'G'
    beq     s3, t0, go
    li      t0, 'B'
    beq     s3, t0, baud
    li      s6, LOAD_BUF
copy:                           # buffer -> addr
    beqz    s5, copied
    lbu     t0, 0(s6)
    sb      t0, 0(s4)
    addi    s6, s6, 1
    addi    s4, s4, 1
    addi    s5, s5, -1
    j       copy
copied:
    mv      a0, s4              # progress on the LEDs / HEX
ack:
    li      a1, 'K'
    jal     t6, putc
    j       cmd

drain:                          # read until the line goes quiet, getb then jumps to timeout
    jal     t5, getb
    j       drain
timeout:                        # no byte for ~0.3 s
    beqz    s3, cmd             # waiting for a command: keep waiting
nak:
    li      a1, 'N'
    jal     t6, putc
    j       cmd

baud:                           # 'K' at the old rate, then the new divisor
    jal     t5, flush
    li      t0, 0x83
    sw      t0, 0x0C(s0)        # LCR, DLAB = 1
    sw      s4, 0x00(s0)        # DLL
    li      t0, 0x03
    sw      t0, 0x0C(s0)        # LCR, 8N1
    j       cmd

go:
    jal     t5, flush           # let the 'K' leave before the next program reprograms the uart
    fence
    fence.i                     # i-cache must not hold anything older than the new images
    csrr    a0, mhartid
    li      a1, DTB_LOAD
    jr      s4

# ---- routines ----
getb:                           # next byte into a1, added to the crc in s1; jumps to timeout if none
    li      t3, TIMEOUT
gb_wait:
    lw      t4, 0x14(s0)
    andi    t4, t4, 1           # LSR.DR
    bnez    t4, gb_got
    addi    t3, t3, -1
    bnez    t3, gb_wait
    j       timeout
gb_got:
    lw      a1, 0x00(s0)        # RBR
    andi    a1, a1, 0xFF
    xor     s1, s1, a1
    li      t2, 8
gb_bit:                         # crc = (crc >> 1) ^ (poly if bit 0 was set)
    andi    t0, s1, 1
    neg     t0, t0
    and     t0, t0, s2
    srli    s1, s1, 1
    xor     s1, s1, t0
    addi    t2, t2, -1
    bnez    t2, gb_bit
    jr      t5

get32:                          # 4 bytes, little endian, into a3
    li      t1, 4
g32_next:
    jal     t5, getb
    srli    a3, a3, 8
    slli    a1, a1, 24
    or      a3, a3, a1
    addi    t1, t1, -1
    bnez    t1, g32_next
    jr      t6

flush:                          # send a1, then wait until the transmitter is empty (link t5)
    jal     t6, putc
tx_empty:
    lw      t4, 0x14(s0)
    andi    t4, t4, 0x40        # LSR.TEMT
    beqz    t4, tx_empty
    jr      t5

putc:                           # wait for THRE, then write a1 to THR
    lw      t4, 0x14(s0)
    andi    t4, t4, 0x20
    beqz    t4, putc
    sw      a1, 0x00(s0)
    jr      t6
