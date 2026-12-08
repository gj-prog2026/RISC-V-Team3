# UART Loader Development Log (Bertha)

A loader in the boot ROM that receives programs from the PC over the UART, writes them to SDRAM and jumps to them. With it I can load OpenSBI, the kernel and the device tree onto the DE10-Lite without rebuilding the FPGA image every time.

| Stage | Summary |
|-------|---------|
| [1](#stage-1-record-format) | Records with an address, length, data and CRC-32; the board answers `K` or `N` |
| [2](#stage-2-fitting-in-the-boot-rom) | `uart_loader.s` fits in 512 bytes with no RAM or stack |
| [3](#stage-3-safe-loading) | Buffer first, copy after the CRC passes; timeout on a dropped byte |
| [4](#stage-4-baud-change-and-jump) | `B` switches to a faster baud; `G` runs `fence.i` and jumps to OpenSBI |
| [5](#stage-5-pc-script-and-memory-map) | `uart_load.py` sends the images; moved the layout to `0x80000000` |
| [6](#stage-6-testing) | Whole-CPU testbench plays the PC; passes |

## Stage 1: Record format

Every record is `cmd(1) addr(4) len(4) data(len) crc(4)`, little endian.

- `L` = load `len` bytes to `addr`, `B` = new baud divisor, `G` = jump to `addr`
- The CRC is CRC-32 (same as Python's `zlib.crc32`) over everything before it
- The board answers `K` if the record is good, `N` if not. A single `P` is a ping, answered `K`.

## Stage 2: Fitting in the boot ROM

The loader runs from the 512-byte boot ROM, so it has no RAM of its own and no stack. I linked the small routines through registers instead (`t5` and `t6`), so nothing needs saving to memory.

The CRC is updated one byte at a time as bytes arrive. The 4 CRC bytes go through the same update, so a good record always ends on the same value (`0xDEBB20E3`), and checking it is one compare.

## Stage 3: Safe loading

- **Buffer first.** Data goes to a buffer at the top of SDRAM and is copied to `addr` only after the CRC passes. A record with a corrupted address can't overwrite something already loaded.
- **Timeout.** If no byte arrives for about 0.3 s, the loader answers `N` and waits for the next record, so a dropped byte can't hang it.
- **Too long.** A record over 4096 bytes is read and thrown away, then answered `N`.
- **Progress.** The end address of the last record is shown on the LEDs and HEX.

## Stage 4: Baud change and jump

- **`B`** sends `K` at the old baud rate, waits for it to finish sending, then switches. Divisor 2 is 390625 baud, about 3.5x faster than the start rate of 111600.
- **`G`** runs `fence.i` so the i-cache can't hold anything older than the new images, then jumps with `a0 = hart id` and `a1 = 0x83F00000` (the device tree), which is what OpenSBI expects.

## Stage 5: PC script and memory map

`fpga/uart_load.py` sends OpenSBI, the kernel and the device tree, splits them into 4096-byte records, and resends a record up to 10 times if it gets `N` or no answer.

I moved the load addresses to `0x80000000` (OpenSBI), `0x80400000` (kernel) and `0x83F00000` (device tree), the same layout as our Linux images. The low copy of the SDRAM at `0x00000000` has the CLINT in the middle of it, so Linux uses the high one.

```bash
./build.sh uart_loader.s --program
python uart_load.py COM5 --sbi fw_jump.bin --kernel Image --dtb ../tests/boot/board.dts --console
```

## Stage 6: Testing

The testbench runs the real loader in the boot ROM on the whole CPU, with the data cache on as on the board, and plays the PC on the UART pins bit by bit. The last thing it loads is a small test program that checks what the loader wrote and sets `a0 = 0x600D`.

```bash
bash tests/boot/run_uart_loader_tb.sh
```

> screenshot to add: `run_uart_loader_tb.sh: PASS, a0 = 0x600D` (`images/uart_loader_tb_pass.png`)

**Test summary:**

- The loader sends `L` at reset and answers a ping.
- A record with a wrong CRC gets `N`.
- After `B`, a ping works at the new baud rate.
- A 3001-byte block over several records, the device tree and the test program all load with `K`.
- After `G`, the test program sees the right `a0`, `a1`, device tree and byte sum, and sets `a0 = 0x600D`.
