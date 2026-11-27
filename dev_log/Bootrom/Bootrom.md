# Boot ROM

This section covers the boot ROM: the first code the CPU runs after reset. It copies OpenSBI, the kernel and the device tree from flash into RAM, then jumps to OpenSBI with `a0 = hartid` and `a1 = dtb address`. It also covers the RTL change that lets the CPU fetch instructions from RAM, and how it was tested.

| File | Description |
|---|---|
| `tests/boot/bootrom.S` | Boot ROM, linked at the reset PC `0xBFC00000` |
| `tests/boot/memmap.inc` | Memory map shared by the boot ROM and the test programs |
| `tests/boot/fake_sbi.S` | Fake OpenSBI, linked at `0x1000` |
| `tests/boot/fake_kernel.S` | Fake kernel, linked at `0x4000` |
| `tests/boot/board.dts` | Device tree source, compiled with `dtc` |
| `tests/boot/mkflash.py` | Packs the three images into `flash.mem` for `$readmemh` |
| `tests/boot/run_boot_tb.sh` | Builds everything and runs the CPU, with and without the cache |
| `rtl/ifu.sv` | Fetches from the boot ROM or from RAM depending on the PC |
| `rtl/Cache/twoway4/tw4_main_memory.sv`, `rtl/data_mem.sv` | New fetch port `IAddr`/`IData`, flash preload |
| `rtl/Cache/twoway4/tw4_cache_top.sv`, `rtl/top.sv` | Wire the fetch port from `PC_F` to the RAM and back |

---

## What it does

1. Read the flash header at `FLASH_BASE` and check the magic word. If it is wrong, `a0 = 0xBAD1`.
2. Copy OpenSBI, the kernel and the dtb into RAM, one word at a time. Each image is read back and compared after it is copied. A mismatch gives `a0 = 0xBAD2`.
3. Set `a0 = 0` (hart id) and `a1 = DTB_LOAD`, then `jalr` to `SBI_LOAD`.

The ROM is 176 bytes, which fits in the 512-byte `instr_mem`.

### Memory map

| Address | Use | Name in `memmap.inc` |
|---|---|---|
| `0xBFC00000` - `0xBFC001FF` | Boot ROM (reset PC), fetch only | - |
| `0x00000000` - `0x00000FFF` | Reserved (project brief) | - |
| `0x00001000` | OpenSBI | `SBI_LOAD` |
| `0x00004000` | Kernel | `KERNEL_LOAD` |
| `0x0000E000` | Device tree | `DTB_LOAD` |
| `0x00010000` | Stack top (grows down) | `STACK_TOP` |
| `0x00010000` - `0x0001FFFF` | Flash window | `FLASH_BASE` |

### Flash format

| Offset | Contents |
|---|---|
| `+0` | magic `0x544F4F42` ("BOOT") |
| `+4` | OpenSBI length in bytes |
| `+8` | kernel length in bytes |
| `+12` | dtb length in bytes |
| `+16` | OpenSBI, then kernel, then dtb (each padded to 4 bytes) |

The lengths are in the header, so the ROM does not need to be rebuilt when an image changes size.

---

## Design decisions

### Fetch from RAM

Before this change the CPU could only fetch from `instr_mem`, and loads and stores could only reach RAM. Code copied into RAM by the boot ROM could never run. The fix is a second read-only port on the RAM array:

| `PC_F` | `Instr_F` comes from |
|---|---|
| `0xBFC00000` - `0xBFC00FFF` | `instr_mem` (boot ROM) |
| anything else | `ram[PC_F[16:2]]` through `IAddr`/`IData` |

The fetch port reads RAM directly, not through the data cache. This is safe because the cache is write-through: a store stalls until RAM has the data. So by the time the boot ROM's `jalr` runs, all copied code is already in RAM, and no cache flush or `fence.i` is needed.

The other side of the split still applies: `lw` cannot read the boot ROM. So the ROM has no data tables, and all constants are built with `li`.

### Flash is part of RAM

The design has no flash chip or SPI controller. The "flash" is the top 64 KB of RAM, and the testbench preloads it with `$readmemh` when it is run with `+flash=<file>`. Without `+flash=`, nothing is preloaded, so every other testbench runs exactly as before. The boot ROM only reads flash with `lw`, so a real memory-mapped flash later only changes `FLASH_BASE`.

### Fake OpenSBI and kernel

Real OpenSBI and Linux can't run on the core yet. They need M-mode CSRs and traps, the M extension, a timer, a UART, and megabytes of RAM (we have 128 KB). Two small programs take their place, so the boot ROM's job can be tested on its own:

- `fake_sbi.S` checks `a0 = 0`, `a1 = 0xE000` and the dtb magic `0xD00DFEED` at `a1`. It then sets `sp` and jumps to the kernel with the same `a0`/`a1`, which is what OpenSBI `fw_jump` does (without the switch to S-mode). Failure gives `a0 = 0xBAD3`.
- `fake_kernel.S` checks the dtb again, then sums 5 + 4 + 3 + 2 + 1 using `jal` calls and stack pushes and pops in RAM. It then sets `a0 = 0xB007`. Failure gives `a0 = 0xBAD4`.

The device tree is real. `board.dts` describes the core (`rv32ima`, 128 KB of memory at 0), and its UART and CLINT nodes are disabled because they are not in the RTL yet.

No CSRs yet, so the hart id is `li a0, 0`. When CSRs are added it becomes `csrr a0, mhartid`.

---

## Testing

`run_boot_tb.sh` does the following:

1. Assembles the boot ROM at `0xBFC00000` into `tests/test_instr_bytes.mem`, the same flow as `run_top_tb.sh`.
2. Assembles the fake OpenSBI at `0x1000` and the fake kernel at `0x4000`.
3. Compiles `board.dts` with `dtc` and packs everything with `mkflash.py`.
4. Runs `tests/tb/top_tb.cpp` with `+flash=` and expected `a0 = 0xB007`, with `DATA_CACHE = 0` and `1`.

`0xB007` can only be reached if every step worked: header found, three copies checked, the right `a0`/`a1` passed on, and the code runs from RAM.

### Results

Both versions pass:

```
tests/boot/build/flash.mem: sbi 52 B, kernel 92 B, dtb 1148 B, total 1308 B
boot ROM: 176 bytes (instr_mem holds 512)
DATA_CACHE=0: PASS (after 6943 cycles)
DATA_CACHE=1: PASS (after 9750 cycles)
```

The cache version is slower because each store stalls until it is written through to RAM.

`PC_F` leaves the boot ROM (`bfc00048` → `bfc0004c` → `bfc00050`) and jumps to OpenSBI at `00001000`:

![Jump from boot ROM to OpenSBI](../../tests/boot/images/bootrom_jump_to_sbi.png)

The kernel finishes and `a0` changes from `0000b000` to `0000b007`, while `PC_F` loops on `403c`/`4040`/`4044` in RAM:

![Kernel sets a0 = 0xB007](../../tests/boot/images/bootrom_kernel_b007.png)

The existing programs (`jal_ret`, `core_selfcheck`) still pass with the new fetch port.

### Failure checks

| `a0` | Meaning | How to trigger it |
|---|---|---|
| `0xBAD1` | Flash header magic wrong | Run without `+flash=`, or change the first word of `flash.mem` |
| `0xBAD2` | Copy read-back mismatch | Change `sw t0, 0(a3)` to `sw zero, 0(a3)` in the copy loop |
| `0xBAD3` | OpenSBI got the wrong `a0`/`a1` | Change `li a1, DTB_LOAD` in the boot ROM |
| `0xBAD4` | Kernel saw a bad dtb or wrong sum | Corrupt the dtb or the loop |

---

## How to Run

From the repo root:

```bash
./tests/boot/run_boot_tb.sh        # both versions
./tests/boot/run_boot_tb.sh 1      # cache only
```

Build output (`.bin`, `flash.mem`, logs, `.vcd`) goes to `tests/boot/build/`, which is gitignored.

> **macOS:** install the tools with Homebrew, then use the `riscv64-elf-` prefix:
> ```bash
> brew install riscv64-elf-binutils dtc googletest
> export CPATH=/opt/homebrew/include
> export MAKEFLAGS="CXX=/usr/bin/clang++ LINK=/usr/bin/clang++"   # conda Verilator clash
> RISCV_PREFIX=riscv64-elf- ./tests/boot/run_boot_tb.sh
> ```
> If GoogleTest is not found at link time, also `export LIBRARY_PATH=/opt/homebrew/lib`.

On Linux: `sudo apt install binutils-riscv64-unknown-elf device-tree-compiler libgtest-dev`, then run the script with no prefix.

---

## FPGA Notes

- `+flash=` and `$readmemh` are simulation only. On an FPGA the images would come from a real flash (e.g. SPI) or be built into a BRAM init file.
- `IData` is a combinational read of the RAM array. Block RAM reads are synchronous, so this won't map to BRAM. A real version needs an instruction cache or a one-cycle fetch with a stall, like the data side.
- The boot ROM only fits 512 bytes in `instr_mem` today. The brief allows 4 KB (`0xBFC00000` - `0xBFC00FFF`).

## Next Steps

To boot real OpenSBI and Linux, the boot ROM stays the same and only `memmap.inc` and the images change. The core needs:

- Zicsr, M-mode CSRs and traps (`mhartid`, `mtvec`, `mepc`, `mcause`, `mret`, ...)
- The M extension (Linux needs at least RV32IMA)
- A CLINT timer and a 16550 UART
- Megabytes of RAM, and a bigger flash window
- S-mode and Sv32 paging (mainline rv32 Linux expects an MMU)
