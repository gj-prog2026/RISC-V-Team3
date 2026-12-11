# UART Loader Development Log (Bertha)

A program in the boot ROM that receives files from the PC over the UART, writes them to SDRAM, then jumps to them. It lets us load OpenSBI, the kernel and the device tree onto the board without rebuilding the FPGA.

| Stage | Summary |
|-------|---------|
| [1](#stage-1-how-the-pc-and-board-talk) | Files are sent in records with a CRC; the board answers `K` (good) or `N` (resend) |
| [2](#stage-2-the-loader) | `uart_loader.s` fits in the 512-byte boot ROM and checks every record |
| [3](#stage-3-the-pc-script) | `uart_load.py` sends the files and resends bad records |
| [4](#stage-4-testing) | Whole-CPU testbench plays the PC; passes |

## Stage 1: How the PC and board talk

Each file is split into records of up to 4 KB. A record has a command, an address, a length, the data and a CRC-32.

- `L`: load the data to the address
- `B`: switch to a faster baud rate
- `G`: jump to the address

The board answers `K` if the CRC is right and `N` if not, so the PC knows to resend.

## Stage 2: The loader

`fpga/programs/uart_loader.s` runs from the boot ROM, which is only 512 bytes and has no RAM or stack, so I kept it small and used registers instead of the stack.

- **Safe writes.** Data goes into a buffer first and is copied to its address only after the CRC passes, so a bad record can't overwrite anything.
- **No hanging.** If a byte doesn't arrive within about 0.3 s, it answers `N` and waits for the next record.
- **Faster baud.** `B` switches from 111600 to 390625 baud, about 3.5x faster.
- **Jump.** `G` runs `fence.i` (so the i-cache has no old instructions), then jumps to OpenSBI with the device tree address in `a1`.

## Stage 3: The PC script

`fpga/tools/uart_load.py` sends OpenSBI to `0x80000000`, the kernel to `0x80400000` and the device tree to `0x83F00000`, then sends `G`. If a record gets `N` or no answer, it sends it again.

```bash
./build.sh uart_loader.s --program
python fpga/tools/uart_load.py COM5 --sbi linux/images/fw_jump.bin --kernel linux/images/Image --dtb linux/images/board.dtb --console
```

## Stage 4: Testing

The testbench runs the real loader on the whole CPU and acts as the PC on the UART pins. The last file it sends is a small test program that checks what was loaded and sets `a0 = 0x600D`.

```bash
bash tests/boot/run_uart_loader_tb.sh
```

![run_uart_loader_tb.sh: PASS, a0 = 0x600D](images/uart_loader_tb_pass.png)

**Test summary:**

- The loader is 472 bytes, so it fits in the boot ROM.
- It answers a ping, and refuses a record with a bad CRC.
- The baud change to 390625 works.
- A data block, the device tree and the test program all load correctly.
- After `G`, the test program finds everything right and sets `a0 = 0x600D`.
