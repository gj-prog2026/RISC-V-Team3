# Booting Linux on our CPU

Everything needed to boot OpenSBI and Linux 6.12 on this branch's CPU (RV32IMAF, Zicsr,
Zifencei, Sv32 MMU, PMP), either in a Verilator simulation or on a Terasic DE10-Lite.
The images are prebuilt and committed, so Buildroot is not needed.

| Folder | What it holds |
|---|---|
| `images/` | Prebuilt boot images (below) |
| `dts/` | Device tree sources for the board |
| `config/` | Kernel config used to build `Image` |
| `sim/` | Verilator sim with a simple memory model (fast) |
| `sim_sdram/` | Verilator sim with the real SDRAM controller and an SDRAM model (slower, closer to the board) |

Evidence from our own runs (board PuTTY logs, sim outputs, the debugging story) is in
[`dev_log/Boot_Linux/`](../dev_log/Boot_Linux/).

## Images

| File | What it is |
|---|---|
| `fw_jump.bin` | OpenSBI v1.6 (M-mode firmware), loaded at `0x80000000` |
| `Image` | Linux 6.12.27 kernel with a BusyBox initramfs, loaded at `0x80400000` |
| `board.dtb` | Board device tree (from `dts/board.dts`): 64 MB SDRAM, UART, CLINT, PLIC; normal boot through init |
| `board_sh.dtb` | Same board, but boots straight to a shell (`rdinit=/bin/sh`), much faster to reach a prompt |
| `System.map` | Kernel symbol addresses, for debugging and profiling |

The CPU has no D extension, so Linux is built soft-float (`rv32ima`, ABI `ilp32`). The FPU is in
the hardware but Linux does not use it. Kernel settings: HZ=100, preemption off, jitter-entropy RNG
off (its self-test is too slow at 12.5 MHz); full config in `config/linux-6.12.27-board.config`.

## 1. Simulation (WSL / Linux; needs verilator, g++, make, python3)

```bash
cd linux/sim
./run_sim.sh opensbi    # OpenSBI banner, about a minute
./run_sim.sh linux      # OpenSBI + kernel boot, 1-2 hours; Ctrl+C when you've seen enough
```

UART output is printed and saved to `opensbi_output.txt` / `linux_output.txt` in the same folder.
`sim_sdram/` works the same way (`cd linux/sim_sdram && ./run_sim.sh linux 200000000`).
Expected output: see `dev_log/Boot_Linux/`.

The sim uses its own device tree (`sim/board_sim.dts`: 128 MB, no PLIC) and preloads the images
into memory, so it does not test the PLIC, the UART interrupt or (in `sim/`) the SDRAM controller.

## 2. DE10-Lite board

**Hardware:** DE10-Lite, USB-Blaster cable (on the board), and a 3.3 V USB-to-serial adapter
(FTDI recommended) on the Arduino header: adapter TX → D0 (PIN_AB5), adapter RX → D1 (PIN_AB6), GND → GND.

**Software:** Quartus Prime Lite (Windows), `riscv64-unknown-elf` binutils and python3 in WSL,
Python with `pyserial` on Windows.

1. Build and program the UART boot loader (from WSL, repo root):
```bash
   cd fpga && ./build.sh programs/uart_loader.s --program && cd ..
```
2. Send the images and open the console (Windows, repo root; change `COM5` to your adapter's port):
```
   python fpga\tools\uart_load.py COM5 --sbi linux\images\fw_jump.bin --kernel linux\images\Image --dtb linux\images\board_sh.dtb --console
```
   The transfer runs at 390625 baud and takes about 15 minutes. Every record is CRC-checked
   and resent if it is corrupted.
3. OpenSBI prints its banner, the kernel boots, and the shell prompt appears after about
   10 minutes (the CPU runs at 12.5 MHz). Try `uname -a`.

Use `board.dtb` instead of `board_sh.dtb` for the normal boot through the init scripts. The kernel
boots fully, but userspace start-up is very slow at 12.5 MHz (see the debug log).

## Rebuilding the images in the future if needed

Buildroot settings are in [`sim/README.md`](sim/README.md#building-the-images-buildroot);
the kernel config is `config/linux-6.12.27-board.config`.
