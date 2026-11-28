# Zifencei (`fence.i`)

This section covers the Zifencei extension: one instruction, `fence.i`, which makes sure every instruction fetched after it sees all the stores made before it. Code that writes instructions into memory and then runs them needs it, for example the boot ROM copying OpenSBI and the kernel into RAM, or Linux loading a program. It also covers the i-cache stub, the new tests, and a fix that makes the `pdf` test run.

| File | Description |
|---|---|
| `rtl/control_unit.sv` | Decodes `fence.i` into a new `FenceI` signal |
| `rtl/pipe_DE.sv` | Carries `FenceI` from Decode to Execute |
| `rtl/hazard_unit.sv` | Holds F/D/E while the i-cache invalidates, then lets the redirect flush |
| `rtl/Cache/icache/icache_stub.sv` | Stand-in i-cache with the flush handshake (`Flush` / `FlushDone`) |
| `rtl/top.sv` | Wires it together, `fence.i` redirects to PC+4 like a jump |
| `tests/asm/fencei.s` | CPU test: writes code with `sw`, `fence.i`, runs it |
| `tests/tb/fencei/fencei_tb_top.sv` | Wraps `control_unit`, `hazard_unit` and `icache_stub` for the unit test |
| `tests/tb/fencei/fencei_tb.cpp` | Unit test, checks every stall and flush signal cycle by cycle |
| `tests/tb/fencei/run_fencei_tb.sh` | Builds and runs the unit test |
| `tests/boot/bootrom.S` | `fence.i` before jumping to OpenSBI |
| `tests/boot/run_boot_tb.sh`, `tests/run_top_tb.sh` | `-march=rv32i_zifencei`, add `icache_stub.sv` |

---

## What it does

`fence.i` is encoded as `0x0000100F`: MISC-MEM opcode `0001111`, `funct3 = 001`. Plain `fence` has the same opcode with `funct3 = 000`.

When `fence.i` reaches Execute:

1. It tells the i-cache to invalidate every line (`ICacheFlush = 1`).
2. It waits in Execute until the i-cache answers `ICacheFlushDone = 1`. Fetch, Decode and Execute are held; Memory and Writeback keep going, so older stores finish.
3. It redirects the PC to its own PC+4, the same way a `jal` redirects. The existing redirect flush clears Decode and Execute, so the instructions that were fetched before the fence are thrown away and fetched again.

---

## Design decisions

### `fence.i` reuses the jump path

Instead of a new flush signal, `fence.i` is treated as a jump to PC+4 in `top.sv`:

```systemverilog
.Jump   (Jump_E || FenceI_E),                                  //fence.i redirects like a jump
assign PCTarget_E = FenceI_E ? PCPlus4_E : PC_E + ImmExt_E;    //fence.i refetches PC+4
```

The hazard unit already flushes D and E on a redirect, so no new flush logic was needed. `PCTarget_E` has to be PC+4: the immediate of `fence.i` is 0, so `PC_E + ImmExt_E` would jump back to the `fence.i` and loop forever.

### Waiting for the i-cache

```systemverilog
assign fencei_wait = FenceI_E && !ICacheFlushDone;
assign Stall_F = CacheStall || fencei_wait || (load_use && !redirect);
assign Stall_E = CacheStall || fencei_wait;
assign Flush_D = !CacheStall && !fencei_wait && redirect;
assign Flush_E = !CacheStall && !fencei_wait && (redirect || load_use);
```

- `fencei_wait` holds F, D and E, but not M and W, so older stores can complete.
- The flushes are blocked while waiting, otherwise the `fence.i` would flush itself out of Execute before the i-cache is done.
- `FenceI_E` is cleared by `clr` in `pipe_DE`, so a `fence.i` that is itself flushed (for example behind a taken branch) never fires.
- Because E is held but M is not, a copy of `fence.i` falls into M each cycle. It is a NOP there (no register or memory write), so this is harmless.

![fence.i waveform](image/fencei_wave.png)

*All four `fence.i`s in `fencei.s` (at 20, 54, 108 and 130 ps). Each time, `FenceI_E` is high for 3 cycles: `Stall_F`/`Stall_E` hold the front end for 2 cycles while the i-cache stub invalidates, then `ICacheFlushDone` goes high and `Flush_D`/`Flush_E` throw away the stale instructions as the PC is redirected to PC+4. `a0` steps through `0x100` (part 1), `0x120` (part 2, the overwritten routine) and `0x124` (part 3, the instruction rewritten right after its own `fence.i`), so each time the new instruction was fetched, not the old one. `PCSrc_E` is already 1 during the stall, but has no effect until the 3rd cycle because `Stall_F` holds the PC and `fencei_wait` blocks the flushes. The other `Flush_D`/`Flush_E` pulses are the `jalr` calls and `ret`s.*

### i-cache stub

We do not have an i-cache yet: fetch reads RAM directly through the boot ROM's `IAddr`/`IData` port. `icache_stub.sv` sits between the RAM and the IFU with the ports a real i-cache would have. Instructions pass straight through, and it fakes the invalidate with a counter (`FLUSH_CYCLES = 2`), so the stall logic is actually exercised. A real i-cache can replace it later without changing anything else.

Without an i-cache, RAM is never stale, so `fence.i` only has to flush the pipeline. The handshake only matters once a real i-cache is in.

### `fence.i` in the boot ROM

The boot ROM dev log says no `fence.i` is needed, because fetch reads RAM directly and the data cache is write-through. That is still true for this core, but the RISC-V spec requires a `fence.i` between writing code and running it, and with an i-cache it would be needed. So `bootrom.S` now does `fence.i` just before `jalr` to OpenSBI. The ROM grows from 176 to 180 bytes.

---

## Testing

### Unit test (`run_fencei_tb.sh`)

`fencei_tb_top.sv` wraps only `control_unit`, `hazard_unit` and `icache_stub`. The C++ testbench drives `Instr_D`, `FenceI_E` and `CacheStall` by hand and checks every stall and flush output:

| Test | Checks |
|---|---|
| decode fence.i | `0x0000100F` gives `FenceI_D = 1` |
| decode others are not fence.i | `fence`, `slli` (also `funct3 = 001`) and `nop` give `FenceI_D = 0` |
| no fence.i, no stall | nothing stalls or flushes without a `fence.i` |
| waits for i-cache, redirects | 2 cycles held (F/D/E stalled, M/W free, no flush), then `PcSrc_E = 1` and D/E flushed |
| waits for older store too | i-cache done but `CacheStall` still high: stays held until the store finishes |
| back to back fence.i | a second `fence.i` waits the full 2 cycles again |

![fence.i unit test: 6 passed](image/fencei_unit_tb.png)

### CPU test (`tests/asm/fencei.s`)

Runs on the full CPU in `run_top_tb.sh`, with and without the data cache. Each part writes machine code into RAM with `sw`, runs `fence.i`, then jumps to it:

1. Build a routine at `0x2000` (`addi a0, zero, 0x100; ret`), call it. Expect `a0 = 0x100`.
2. Overwrite the routine's first instruction with `addi a0, a0, 0x20`, `fence.i`, call it again. Expect `0x120`.
3. A routine at `0x3000` overwrites the instruction right after its own `fence.i`. That instruction has already been fetched when the `sw` writes it, so only a working pipeline flush runs the new one. Expect `0x124`; the old instruction would give `0x121`.

Pass is `a0 = 0xF1`; part *n* failing gives `0xBADn`.

### Results

```
fence.i unit test:  6 passed, 0 failed

=== Pipelined CPU, no cache (DATA_CACHE = 0) ===     === with cache (DATA_CACHE = 1) ===
core_selfcheck  0x600D  PASS  135                     core_selfcheck  0x600D  PASS  152
addi_bne        0xFE    PASS  1276                    addi_bne        0xFE    PASS  1276
li_add          0x3E8   PASS  7                       li_add          0x3E8   PASS  7
lbu_sub         0x12C   PASS  11                      lbu_sub         0x12C   PASS  24
jal_ret         0x35    PASS  28                      jal_ret         0x35    PASS  28
pdf             0x3C03  PASS  187447                  pdf             0x3C03  PASS  232338
fencei          0xF1    PASS  76                      fencei          0xF1    PASS  84
All 14 runs passed.

boot ROM:      180 bytes (instr_mem holds 512)
DATA_CACHE=0: PASS (after 6948 cycles)
DATA_CACHE=1: PASS (after 9755 cycles)
```

![run_top_tb: all 14 runs passed](image/run_top_tb.png)

![Boot test: both versions pass](image/boot_tb.png)

The boot test takes 5 cycles longer than before (6943 → 6948, 9750 → 9755). That is the cost of the one new `fence.i`: the 2-cycle wait for the stub plus the instructions thrown away and refetched after the redirect.

---

## Fixing the `pdf` test

`pdf` was failing on main before this work, with `a0 = 0xC8` instead of `0x3C03`. `pdf.s` reads its samples from `0x10000`, but nothing ever loaded `tests/reference/gaussian.mem` into RAM, so it read zeros: every sample went into bin 0, which hit the limit of 200 first, so the sum was 200 = `0xC8`.

`run_top_tb.sh` now converts `gaussian.mem` (16 bytes per line) into 32-bit little-endian words with an `@4000` address line (word `0x4000` = byte `0x10000`) and passes it with the boot ROM's `+flash=` preload, for `pdf` only. The script also uses `sed` instead of `grep -P`, which macOS `grep` does not support.

---

## Running on macOS

Verilator from conda uses conda's own compiler, which fails on the macOS C++ headers. These settings make it use the system `clang++`, the Homebrew GoogleTest and the Homebrew RISC-V binutils:

```bash
export MAKEFLAGS="CXX=/usr/bin/clang++ LINK=/usr/bin/clang++"
export PATH=/opt/miniconda3/bin:$PATH
export CPLUS_INCLUDE_PATH=/opt/homebrew/include
export LIBRARY_PATH=/opt/homebrew/lib
export RISCV_PREFIX=riscv64-elf-
```

---

## Next steps

- Replace `icache_stub.sv` with a real i-cache (same ports). `fence.i` then really invalidates lines; nothing else changes.
- Update `run_top_vbuddy.sh` and `run_f1_vbuddy.sh`: add `icache_stub.sv` to `SRCS` and use `-march=rv32i_zifencei`.
