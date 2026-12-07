# OpenSBI and Linux on our CPU (Verilator simulation)

Runs the real, unmodified OpenSBI v1.6 firmware and Linux 6.12 kernel (with a BusyBox root
filesystem) on a cycle-accurate Verilator simulation of this branch's RTL. Everything the CPU
sends to its UART is printed to the terminal.

Result: OpenSBI starts in M-mode, the kernel boots in S-mode with Sv32 virtual memory, BusyBox
`init` and the start-up scripts run in U-mode, and the system reaches `buildroot login:` after
about 4.5 billion cycles.

## Run it (WSL, from this folder)

```bash
./run_sim.sh opensbi     # OpenSBI banner, about a minute
./run_sim.sh linux       # full boot to the login prompt, 1-2 hours; Ctrl+C once it appears
```

The output is also saved to `opensbi_output.txt` / `linux_output.txt`. The kernel timestamps
count CLINT timer ticks at 12.5 MHz, so they are also how long the boot would take on the
DE10-Lite at 12.5 MHz.

## Files

| File | What it is |
| --- | --- |
| `run_sim.sh` | Copies `rtl/` into `work/`, makes the two simulation-only changes, builds the images into memory, builds with Verilator and runs |
| `board_sim.dts` / `.dtb` | Simulation device tree: RV32IMA with Sv32, 128 MB RAM at 0x80000000, 16550 UART at 0x10000000 (reg-shift 2, reg-io-width 4, clock 1843200, no interrupt), CLINT at 0x02000000, timer at 12.5 MHz. No PLIC |
| `stub.S` / `rom.mem` | 4-instruction boot ROM: a0 = 0, a1 = 0x87F00000 (device tree), jump to OpenSBI at 0x80000000 |
| `sim_tb.cpp` | Testbench: reset, then run N cycles with no waveform |

Memory layout in the sim: OpenSBI (`fw_jump.bin`) at 0x80000000, kernel `Image` at 0x80400000,
device tree at 0x87F00000.

Simulation-only changes, made to the copy in `work/` and never to `rtl/`:
the main memory model is 128 MB instead of 32 MB, and the UART prints each character
written to its transmit register. The CPU logic is unchanged.

## How the sim differs from the board

The OpenSBI and kernel images are the same, but the platform around them is not:

| | Verilator sim | DE10-Lite board |
| --- | --- | --- |
| Device tree | `board_sim.dts` | `tests/boot/board.dts` |
| RAM | 128 MB, `tw4_main_memory` model | 64 MB SDRAM through `sdram_ctrl` and `mem_arbiter` |
| PLIC | none | 0x0C000000 |
| UART interrupt | none | PLIC irq 1 |
| UART clock-frequency | 1843200 (divisor 1) | 12500000 (divisor 7, about 111600 baud) |
| DTB address | 0x87F00000 | 0x83F00000, moved by OpenSBI to 0x82200000 |
| How images get in | preloaded (`+flash`) | UART loader, see `fpga/README.md` |

So a boot in the sim does not test the PLIC, the UART interrupt or the SDRAM controller.
`run_sim.sh` cannot use the SDRAM model yet (`sdram_model` has no file preload).

## Building the images (Buildroot)

The images are not in git. With the settings below the kernel `Image` is 25.9 MB
(26.2 MB in memory, 0x80400000 - 0x81CFC8A0 on the board) and `fw_jump.bin` is 263 KB;
before the kernel config was trimmed it was about 43 MB. Build them with Buildroot in WSL;
the first build takes about 1-2 hours.

1. `make qemu_riscv32_virt_defconfig`, then in `make menuconfig`:
   - Target options: RISC-V 32-bit, ISA with I, M and A only (F, D and C off), ABI `ilp32`
   - Filesystem images: initial RAM filesystem linked into the kernel
   - Bootloaders → opensbi → Additional build variables: `PLATFORM_RISCV_ISA=rv32ima_zicsr_zifencei`
     (OpenSBI otherwise uses compressed instructions, which our CPU doesn't have)
2. `make linux-menuconfig`: turn off `EFI` first (it forces compressed instructions on), then
   `RISCV_ISA_C` and `FPU`. To fit the board's 64 MB, also turn off `MODULES` (the default
   config installs 20 MB of GPU and media driver modules), `DRM`, `MEDIA_SUPPORT`, `SOUND`,
   `USB_SUPPORT`, `PCI`, `DEBUG_VM_PGTABLE`, `BLOCK`, `NETDEVICES`, `WIRELESS`, `IPV6`,
   `NETFILTER`, `NET_9P`, `NFS_FS`, `VT`, `VIRTIO_MENU` and `FTRACE`, and turn on
   `CC_OPTIMIZE_FOR_SIZE`.
3. In `make menuconfig`, System configuration → Network interface to configure through DHCP:
   leave it empty (there is no network card, and the start-up script would wait for `eth0`).
4. `rm -rf output/target/lib/modules` (Buildroot never deletes old files from `output/target`),
   then `make linux-rebuild` and `make`. The images are `output/images/fw_jump.bin` and
   `output/images/Image`, with a 4.3 MB root filesystem built into the kernel.

With these settings the image boots to the login prompt in QEMU with `-m 64M`, the board's
memory size: `free -m` shows 40 MB total and 29 MB available at the prompt.

The board device tree is `tests/boot/board.dts` (the old `fpga/linux/board.dts` was deleted;
the version without the PLIC is in commit `97b9a8c`). It has 64 MB of SDRAM, the PLIC, the UART
on PLIC irq 1 and the UART clocked at the real 12.5 MHz (Linux sets the baud divisor to 7, about
111600 baud). Bootargs: `console=ttyS0,115200 earlycon=sbi`.

The same images boot in QEMU with the emulated CPU limited to our extensions (QEMU uses its own
`virt` device tree, not ours):

```bash
output/host/bin/qemu-system-riscv32 -M virt -m 128M -nographic \
  -cpu rv32,c=false,f=false,d=false,zfa=false,h=false,zba=false,zbb=false,zbc=false,zbs=false,zicbom=false,zicboz=false,zawrs=false,sstc=false,svvptc=false,zihintntl=false,zihintpause=false,zihpm=false \
  -bios output/images/fw_jump.bin -kernel output/images/Image -append "console=ttyS0 earlycon=sbi"
```
