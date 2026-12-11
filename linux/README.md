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
| `board.dtb` | Board device tree (from `dts/board.dts`): 64 MB SDRAM, UART0 (console, `0x10000000`), UART1 (link to Board C, `0x10001000`), CLINT, PLIC; normal boot through init |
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

**Hardware:** DE10-Lite with its USB-Blaster cable, and a 3.3 V USB-to-serial adapter
(we used an FTDI TTL-234X-3V3) on the Arduino header:

| Adapter | DE10-Lite | FPGA pin |
|---|---|---|
| TX | D0 (UART0 RX) | `PIN_AB5` |
| RX | D1 (UART0 TX) | `PIN_AB6` |
| GND | GND | |

**Software:** Quartus Prime Lite on Windows; `riscv64-unknown-elf` binutils, python3 and `dtc` in WSL;
Python with `pyserial` on Windows (`pip install pyserial`).

Before you start:
- Plug in **only this board's** USB-Blaster: `build.sh --program` programs the first cable it finds.
- Find the adapter's COM port in Windows Device Manager → Ports (COM & LPT). The commands below use `COM6`.
- Close PuTTY or anything else using that COM port.

### 2.1 Build and program the board (WSL, repo root, about 15 minutes)
```bash
cd fpga && ./build.sh programs/uart_loader.s --program && cd ..
```
The bitstream is volatile: if the board loses power, run the programming step again
(no recompile needed: `quartus_pgm -m jtag -o "p;fpga/output_files/de10_lite_sdram.sof"`).

### 2.2 Send the images and boot (about 27 minutes to the login prompt)
From WSL, repo root (Windows Python, so it can open the COM port):
```bash
python.exe -u fpga/tools/uart_load.py COM6 --sbi linux/images/fw_jump.bin --kernel linux/images/Image --dtb linux/images/board.dtb --console | tee board_boot.log
```
or from a Windows command prompt in the repo root:
```
python fpga\tools\uart_load.py COM6 --sbi linux\images\fw_jump.bin --kernel linux\images\Image --dtb linux\images\board.dtb --console
```

| Stage | Time (measured) |
|---|---|
| UART transfer (390625 baud, every record CRC-checked and resent if corrupted) | about 16.5 min |
| OpenSBI banner, kernel boot to `Run /init` | about 4 min |
| init scripts (syslogd, klogd, sysctl, network, crond) to `buildroot login:` | about 6 min |

`Starting network: … eth0 … timeout! FAIL` is expected: the board has no Ethernet.

When `buildroot login:` appears, press Ctrl+C (the board keeps running), open PuTTY on the same
COM port at 115200 baud, press Enter and log in as **`root`** (no password).

Notes:
- Type slowly: the UART has no receive FIFO, so pasted text and arrow keys (multi-byte sequences)
  can lose characters.
- Do not power-cycle or reprogram the board after loading: the images live in SDRAM and the load
  would have to be repeated.
- `board_sh.dtb` instead of `board.dtb` skips the init scripts and boots straight to a root shell
  (`rdinit=/bin/sh`), which is quicker to reach a prompt.

Quick checks once logged in: `uname -a`, `cat /proc/cpuinfo` (`isa: rv32ima…`, `mmu: sv32`), `ps`, `free`.

### 2.3 Demo: PMP protects OpenSBI from Linux

The OpenSBI banner (scroll back in the console or the log) shows the PMP regions it programmed:
```
Domain0 Region00 : 0x10000000-0x10000fff M: (I,R,W) S/U: (R,W)     UART0
Domain0 Region01 : 0x02000000-0x0200ffff M: (I,R,W) S/U: ()        CLINT
Domain0 Region02 : 0x80040000-0x8005ffff M: (R,W)   S/U: ()        OpenSBI data
Domain0 Region03 : 0x80000000-0x8003ffff M: (R,X)   S/U: ()        OpenSBI code
Domain0 Region04 : 0x0c000000-0x0fffffff M: (I,R,W) S/U: (R,W)     PLIC
Domain0 Region05 : 0x00000000-0xffffffff M: ()      S/U: (R,W,X)   everything else
Boot HART PMP Count : 16
```
On the board, read physical addresses from Linux with BusyBox `devmem`:
```sh
dmesg -n 1
t() { if devmem $1 >/tmp/v 2>/dev/null; then echo "$1 ALLOWED $(cat /tmp/v)"; else echo "$1 BLOCKED"; fi; }
t 0x10000014
t 0x0200BFF8
t 0x80000000
t 0x80040000
dmesg | grep "cause:" | tail -3
```
Expected:
```
0x10000014 ALLOWED 0x00000060     UART0 line status register (Region00)
0x0200BFF8 BLOCKED                CLINT mtime (Region01)
0x80000000 BLOCKED                OpenSBI code (Region03)
0x80040000 BLOCKED                OpenSBI data (Region02)
... cause: 00000005               load access fault, raised by the PMP checker
```
`devmem` is killed with a segmentation fault (exit code 139), and Linux keeps running.

Known limitation: the SDRAM controller decodes only address bits 25:0, so OpenSBI's memory also
appears at other addresses covered by Region05. `t 0x08000000` returns `0x00050433`, OpenSBI's first
instruction. A full address decode (or extra PMP regions for the aliases) would close this.

### 2.4 Demo: Board C sends accelerometer readings to Linux on Board B

Board C (flight controller, branch `feature/board-c-link`) runs `fpga/programs/accel_uart.s` from the
MAX 10's internal flash, so it starts on its own whenever it gets 5 V (USB or a power bank).
To program it once on that branch: `./build.sh programs/accel_uart.s`, then
`quartus_pgm -m jtag -o "p;output_files/de10_lite_sdram.pof"`.

Wiring, with both boards powered:

| Board C | Board B | Board B pin |
|---|---|---|
| D1 (UART TX) | D2 (UART1 RX) | `PIN_AB7` |
| GND | GND | |

On Board B's Linux:
```sh
dmesg | grep ttyS1
stty -F /dev/ttyS1 115200 raw -echo
cat /dev/ttyS1
```
`dmesg` shows `ttyS1 at MMIO 0x10001000`. Lines such as `X=+0002 Y=+0005 Z=+0231` (raw counts,
256 = 1 g) arrive about twice a second and follow the tilt of Board C. Ctrl+C stops `cat`.
Board C waits about 10 ms after each byte because UART1 has a one-byte receive register; the odd
character can still be dropped (`cat /proc/tty/driver/serial` shows the overrun count `oe:`).

## Rebuilding the images in the future if needed

Buildroot settings are in [`sim/README.md`](sim/README.md#building-the-images-buildroot);
the kernel config is `config/linux-6.12.27-board.config`.
