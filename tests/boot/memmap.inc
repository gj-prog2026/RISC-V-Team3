# boot memory map, used by bootrom.S, fpga/programs/uart_loader.s and the test programs
# The 64 MB SDRAM only decodes address bits 25:0, so 0x80000000 - 0x83FFFFFF reaches all of it
# (same layout as the OpenSBI / Linux images in linux/images). The low copy, 0x00000000 - 0x03FFFFFF,
# has the CLINT at 0x02000000 in the middle, so Linux uses the high one.
    .equ RAM_BASE,     0x80000000
    .equ RAM_SIZE,     0x04000000   # 64 MB
    .equ SBI_LOAD,     0x80000000   # opensbi (fw_jump)
    .equ KERNEL_LOAD,  0x80400000   # kernel
    .equ DTB_LOAD,     0x83F00000   # device tree
    .equ LOAD_BUF,     0x83FF0000   # uart loader record buffer, the top 64 KB
    .equ LOAD_MAX,     4096         # uart loader: largest record
    .equ FLASH_BASE,   0x81000000   # flash window for bootrom.S (simulation only)
    .equ STACK_TOP,    0x80800000
    .equ UART_BASE,    0x10000000   # 16550, reg-shift 2
    .equ BOOT_MAGIC,   0x544F4F42   # "BOOT"
    .equ FDT_MAGIC_LE, 0xEDFE0DD0   # 0xD00DFEED read as little endian
