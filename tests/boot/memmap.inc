# boot memory map, used by bootrom.S, fpga/uart_loader.s and the test programs
# 32 MB of SDRAM for Linux (0x00000000 - 0x01FFFFFF): the CLINT at 0x02000000 sits inside the 64 MB chip
    .equ RAM_SIZE,     0x02000000
    .equ SBI_LOAD,     0x00000000   # opensbi (fw_jump)
    .equ KERNEL_LOAD,  0x00400000   # kernel
    .equ DTB_LOAD,     0x01F00000   # device tree
    .equ LOAD_BUF,     0x01FF0000   # uart loader record buffer, above the dtb
    .equ LOAD_MAX,     4096         # uart loader: largest record
    .equ FLASH_BASE,   0x01000000   # flash window for bootrom.S (simulation only)
    .equ STACK_TOP,    0x00800000
    .equ UART_BASE,    0x10000000   # 16550, reg-shift 2
    .equ BOOT_MAGIC,   0x544F4F42   # "BOOT"
    .equ FDT_MAGIC_LE, 0xEDFE0DD0   # 0xD00DFEED read as little endian
