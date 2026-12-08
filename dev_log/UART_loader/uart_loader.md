# UART Program Loader Development Log (Bertha)

A loader in the boot ROM that takes programs from a PC over the UART and writes them to the SDRAM, then jumps to them. It lets us load OpenSBI, the kernel and the device tree onto the DE10-Lite without rebuilding the FPGA image each time.

| Stage | Summary |
|-------|---------|
| [1](#stage-1-record-format) | Records with a command, address, length, data and CRC-32; the board answers `K` or `N` |
| [2](#stage-2-the-loader-in-the-boot-rom) | `uart_loader.s`: fits in the 512-byte ROM, no RAM or stack of its own |
| [3](#stage-3-safe-writes-and-timeouts) | Data goes to a buffer first; a dropped byte times out instead of hanging |
| [4](#stage-4-faster-baud-and-go) | `B` switches baud; `G` does `fence.i` and jumps with `a0` / `a1` set for OpenSBI |
| [5](#stage-5-pc-side-script) | `uart_load.py` sends the images and resends bad records |
| [6](#stage-6-testbench) | Whole-CPU testbench plays the PC; target program checks what was loaded |

## Stage 1: Record format

Every record is little endian:

| Field | Bytes | Meaning |
|-------|-------|---------|
| `cmd` | 1 | `L` load, `B` new baud divisor, `G` go |
| `addr` | 4 | Load address, divisor (`B`) or jump address (`G`) |
| `len` | 4 | Data length; 0 for `B` and `G` |
| data | `len` | Up to 4096 bytes |
| `crc` | 4 | CRC-32 (same as `zlib.crc32`) of everything before it |

The board answers `K` for a good record and `N` for a bad CRC, a record that is too long, or a byte that didn't arrive in time. A lone `P` is a ping, answered `K`.

## Stage 2: The loader in the boot ROM

`fpga/uart_loader.s` runs from the 512-byte boot ROM, so it has no RAM of its own and no stack. Routines link through registers instead: `getb` and `flush` return through `t5`, `get32` and `putc` through `t6`. At reset it sets the 16550 UART to divisor 7 (12.5 MHz / (16 × 7) = 111600 baud, 8N1), shows `10AD` on the HEX displays and sends `L`, so a terminal shows the loader is up.

The CRC is updated one byte at a time in `getb` using the reflected polynomial `0xEDB88320`. The 4 CRC bytes go through the same update, so a good record always leaves the fixed value `0xDEBB20E3`, and the check is one compare.

## Stage 3: Safe writes and timeouts

- **Buffer first.** Data is written to `LOAD_BUF` (the top 64 KB of SDRAM) and copied to `addr` only after the CRC passes. A record with a corrupted address can't overwrite something that was already loaded.
- **Too long.** If `len` is over 4096, the loader reads until the line goes quiet, then answers `N`.
- **Timeouts.** `getb` gives up after about 0.3 s with no byte and answers `N`, so a dropped byte can't leave the loader waiting forever. While it waits for a command byte there is no timeout.
- **Progress.** After each load, `a0` (shown on the LEDs and HEX) is the end address of the last record.

## Stage 4: Faster baud and go

- **`B`** sends `K` at the old rate, waits until the transmitter is empty, then writes the new divisor. Divisor 2 is 390625 baud.
- **`G`** sends `K`, waits for it to leave, then runs `fence` and `fence.i` so the i-cache can't hold anything older than the new images. It jumps to `addr` with `a0 = mhartid` and `a1 = 0x83F00000` (the device tree), which is what OpenSBI expects. The D-cache is write-through, so the SDRAM is already up to date.

## Stage 5: PC side script

`fpga/uart_load.py` (pyserial) sends OpenSBI to `0x80000000`, the kernel to `0x80400000` and the device tree to `0x83F00000` (it runs `dtc` if given a `.dts`), then sends `G`. It pings first, switches both ends to divisor 2 by default, splits each image into 4096-byte records, and resends a record up to 10 times on `N` or no answer.

```bash
./build.sh uart_loader.s --program
python uart_load.py COM5 --sbi fw_jump.bin --kernel Image --dtb ../tests/boot/board.dts --console
```

## Stage 6: Testbench

`tests/tb/uart_loader_tb.cpp` runs the real loader in the boot ROM on the whole CPU, with the data cache on as on the board. It plays the PC on `uart_rx` / `uart_tx` bit by bit. The last thing it loads is `tests/boot/loader_target.S`, a small program that checks what the loader wrote and sets `a0 = 0x600D`.

```bash
bash tests/boot/run_uart_loader_tb.sh
```

> screenshot to add: `run_uart_loader_tb.sh: PASS, a0 = 0x600D` (`images/uart_loader_tb_pass.png`)

**Test summary:**

- The loader sends `L` at reset and answers a ping with `K`.
- A record with a wrong CRC gets `N`.
- `B` switches to divisor 2 (390625 baud); the `K` comes at the old rate and a ping works at the new one.
- A 3001-byte block (odd length, several records), its length and byte sum, the device tree and the target program all load with `K`.
- After `G`, the target program finds `a0 = 0`, `a1 = 0x83F00000` with a valid device tree there, and the right byte sum, then sets `a0 = 0x600D`.
- The run prints the speed of each load: about 37 KB/s for large records at 12.5 MHz.
