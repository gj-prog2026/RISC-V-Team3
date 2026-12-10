# DE10-Lite FPGA build

Builds this branch's CPU (`rtl/`) for the Terasic DE10-Lite (MAX 10 `10M50DAF484C7G`) and
programs the board. To boot Linux, follow [`linux/README.md`](../linux/README.md); this page
explains the build itself.

The CPU runs at 12.5 MHz from a PLL (Fmax is about 15 MHz). UART0 (console) is on the Arduino
header D0 (RX, `PIN_AB5`) / D1 (TX, `PIN_AB6`), through a 3.3 V USB-to-serial adapter.

## Build

```bash
./build.sh                                  # programs/uart_loader.s (the Linux boot loader)
./build.sh programs/f1_board.s --program    # any program: build, then program over USB-Blaster
./build.sh programs/uart_loader.s --no-compile   # only regenerate the ROM and the file list
```

`build.sh` assembles the program at the reset address `0xBFC00000` (4 KB boot ROM), turns it into
`instr_mem_fpga.sv` (`make_rom.py`; Quartus ignores `$readmemh` on `rtl/instr_mem.sv`), rebuilds
`de10_lite_sdram.qsf` from the RTL file list in `tests/run_top_tb.sh` (`make_qsf.sh`), compiles
with Quartus and, with `--program`, loads the `.sof` over JTAG.

Needs `riscv64-unknown-elf` binutils and python3 in WSL, and Quartus Prime Lite on Windows (set
`QUARTUS_BIN` to Quartus's `bin64` folder if `quartus_sh.exe` is not found).

## Files

| File | What it is |
|---|---|
| `build.sh` | One-command build (above) |
| `make_rom.py`, `make_qsf.sh` | Generate `instr_mem_fpga.sv` and `de10_lite_sdram.qsf` (both committed, so the project also opens directly in Quartus) |
| `de10_top.sv` | Board top level: PLL, pins, CPU, SDRAM, UARTs |
| `de10_lite_sdram.qpf` / `.sdc` | Quartus project and timing constraints |
| `pins_board.qsf`, `pins_sdram.qsf` | Pin assignments (pasted into the `.qsf` by `make_qsf.sh`) |
| `programs/uart_loader.s` | Boot ROM program that receives OpenSBI, the kernel and the DTB over the UART |
| `programs/f1_board.s` | F1 lights on LEDR / HEX, a quick "does the board work" test |
| `programs/sdram_test.s` | Writes and reads back all 64 MB of SDRAM, prints the result over the UART |
| `programs/debug/` | Bring-up tools: UART memory monitor, SDRAM timing diagnostics |
| `tools/uart_load.py` | PC side of the loader (Windows Python + pyserial) |

## UART boot loader

`uart_loader.s` takes CRC-checked records over the UART, writes them to SDRAM and answers `K`/`N`
for each, then jumps to `0x80000000` with `a0` = hart ID and `a1` = `0x83F00000` (the DTB).
`uart_load.py` sends OpenSBI, the kernel and the DTB, resends bad records and shows progress.

UART speed: the divisor is set by software. The loader starts at divisor 7 (12.5 MHz / (16 × 7) =
111600 baud; the PC side uses 115200, 3% off is within UART tolerance). By default `uart_load.py`
switches both ends to divisor 2 = 390625 baud (about 15 minutes for the 25.9 MB kernel);
`--divisor 7` stays at 111600 baud (about 45 minutes) if the adapter can't do 390625.
OpenSBI and Linux work out the divisor from `clock-frequency` (12500000) in the device tree.

| Address | What |
|---|---|
| `0x80000000` | OpenSBI `fw_jump.bin` |
| `0x80400000` | kernel `Image` |
| `0x82200000` | DTB after OpenSBI moves it |
| `0x83F00000` | DTB as loaded |
| `0x83FF0000` | loader record buffer (top 64 KB) |

The SDRAM decodes address bits 25:0, so `0x80000000`–`0x83FFFFFF` is all 64 MB. Full memory map:
`tests/boot/memmap.inc`. Loader simulation: `tests/boot/run_uart_loader_tb.sh`.

The history of getting Linux to boot on the board (SDRAM read timing, the fence.i and page-table
walker deadlocks, kernel configuration) is in [`dev_log/Boot_Linux/`](../dev_log/Boot_Linux/).