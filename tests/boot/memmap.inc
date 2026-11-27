# boot memory map, used by bootrom.S and the test programs
    .equ FLASH_BASE,   0x00010000   # flash window (top 64 KB of ram)
    .equ SBI_LOAD,     0x00001000   # opensbi
    .equ KERNEL_LOAD,  0x00004000   # kernel
    .equ DTB_LOAD,     0x0000E000   # device tree
    .equ STACK_TOP,    0x00010000
    .equ BOOT_MAGIC,   0x544F4F42   # "BOOT"
    .equ FDT_MAGIC_LE, 0xEDFE0DD0   # 0xD00DFEED read as little endian
