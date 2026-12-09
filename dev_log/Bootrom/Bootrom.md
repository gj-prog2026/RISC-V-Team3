# Boot ROM Development Log (Bertha)

The boot ROM is the first code after reset. It copies OpenSBI, the kernel and the device tree from flash into RAM, then jumps to OpenSBI with `a0 = hartid` and `a1 = dtb address`.

| Stage | Summary |
|-------|---------|
| [1](#stage-1-what-the-rom-does) | Memory map, flash header and the copy-and-check loop |
| [2](#stage-2-fetching-from-ram) | Added a fetch port on RAM so code copied there can run |
| [3](#stage-3-flash-and-fake-firmware) | Flash = top 64 KB of RAM, preloaded in simulation; fake OpenSBI and kernel to test the ROM on its own |
| [4](#stage-4-testing) | Boot test reaches `a0 = 0xB007` with and without the cache; a failure code for each step |

## Block diagram

![Boot ROM block diagram](images/bootrom_block_diagram.png)

The boot flow: after reset the PC starts in the boot ROM, which checks the flash header, copies and verifies OpenSBI, the kernel and the device tree into RAM, runs `fence.i`, then jumps to OpenSBI. `mkflash.py` builds the flash image and the fake OpenSBI and kernel are used to test it.

## Stage 1: What the ROM does

1. Check the magic word in the flash header. Wrong → `a0 = 0xBAD1`.
2. Copy OpenSBI, the kernel and the dtb into RAM, then read each one back and compare. Mismatch → `a0 = 0xBAD2`.
3. Set `a0 = 0`, `a1 = DTB_LOAD`, `fence.i`, and `jalr` to OpenSBI.

| Address | Use |
|---|---|
| `0xBFC00000` | Boot ROM (reset PC), fetch only |
| `0x80000000` | OpenSBI |
| `0x80400000` | Kernel |
| `0x80800000` | Stack top (grows down) |
| `0x81000000` | Flash window, 64 KB (simulation only) |
| `0x83F00000` | Device tree |

The 64 MB SDRAM is at `0x80000000` - `0x83FFFFFF`, the same layout as the OpenSBI and Linux images. I first used low addresses (OpenSBI at `0x00001000`), but the low copy of the SDRAM has the CLINT at `0x02000000` in the middle, so I moved everything to the high copy.

The flash header is the magic `0x544F4F42` ("BOOT") and the three image lengths, followed by the images. Because the lengths are in the header, the ROM doesn't need rebuilding when an image changes size. Addresses live in `tests/boot/memmap.inc`, shared by the ROM and the test programs.

## Stage 2: Fetching from RAM

**Problem: copied code could never run.** Fetch could only read the boot ROM, and only loads and stores could reach RAM. Fixed by adding a read-only fetch port on the RAM, and `ifu.sv` now fetches from the boot ROM for `0xBFC00000` - `0xBFC00FFF` and from RAM for everything else.

The other direction still doesn't work: `lw` can't read the boot ROM, so the ROM has no data tables and builds every constant with `li`.

## Stage 3: Flash and fake firmware

There's no flash chip, so in simulation the "flash" is a 64 KB window of RAM at `0x81000000`. The testbench preloads it when run with `+flash=<file>`; without it, every other test runs as before.

Two small programs stand in for OpenSBI and Linux, so the ROM can be tested on its own:

- **`fake_sbi.S`** checks `a0`, `a1` and the dtb magic, then jumps to the kernel like OpenSBI `fw_jump`. Fail → `0xBAD3`.
- **`fake_kernel.S`** checks the dtb, runs a small sum with `jal` calls and stack use in RAM, then sets `a0 = 0xB007`. Fail → `0xBAD4`.

The device tree (`board.dts`) is real, and `mkflash.py` packs the three images into `flash.mem`.

## Stage 4: Testing

`tests/boot/run_boot_tb.sh` builds the ROM, both fake programs and the dtb, packs `flash.mem`, then runs the CPU expecting `a0 = 0xB007`, with and without the data cache.

```bash
bash tests/boot/run_boot_tb.sh
```

`PC_F` leaves the ROM (`bfc0004c` → `bfc00050` → `bfc00054`) and jumps to OpenSBI at `80000000`:

![Jump from boot ROM to OpenSBI](../../tests/boot/images/bootrom_jump_to_sbi.png)

The kernel finishes: `a0` goes from `0000b000` to `0000b007` while `PC_F` loops in RAM:

![Kernel sets a0 = 0xB007](../../tests/boot/images/bootrom_kernel_b007.png)

**Test summary:**

- The ROM finds the flash header, copies OpenSBI, the kernel and the device tree into RAM, and checks each copy.
- It jumps to OpenSBI with `a0 = 0` and `a1` = the device tree address.
- The fake OpenSBI and kernel run from RAM and the kernel sets `a0 = 0xB007`, with the data cache off and on.
- Each failure has its own code in `a0`; the table shows how to trigger it.

**Failure codes**, and how to trigger each one:

| `a0` | Meaning | How to trigger it |
|---|---|---|
| `0xBAD1` | Bad flash magic | Run without `+flash=` |
| `0xBAD2` | Copy read-back mismatch | `sw t0, 0(a3)` → `sw zero, 0(a3)` in the copy loop |
| `0xBAD3` | OpenSBI got the wrong `a0` / `a1` | Change `li a1, DTB_LOAD` |
| `0xBAD4` | Kernel saw a bad dtb or wrong sum | Corrupt the dtb or the loop |

## Next

- Use `csrr a0, mhartid` now that the core has CSRs (the ROM still uses `li a0, 0`).
