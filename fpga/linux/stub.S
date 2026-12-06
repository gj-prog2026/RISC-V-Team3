# Boot ROM for the Linux simulation (assembled bytes are in rom.mem).
# The simulation preloads fw_jump.bin at 0x80000000, Image at 0x80400000 and the
# device tree at 0x87F00000, so the ROM only has to hand over to OpenSBI:
#   a0 = hart id, a1 = device tree address, jump to OpenSBI
.text
.globl main
main:
    li   a0, 0
    li   a1, 0x87F00000
    li   t0, 0x80000000
    jr   t0
