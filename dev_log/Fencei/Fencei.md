# Zifencei (`fence.i`) Development Log (Bertha)

`fence.i` makes sure instructions fetched after it see every store made before it. The boot ROM needs it after copying OpenSBI and the kernel into RAM, and Linux needs it when loading a program. This log also covers the i-cache that `fence.i` invalidates.

| Stage | Summary |
|-------|---------|
| [1](#stage-1-decode-and-reuse-the-jump-path) | Decode `fence.i`; it redirects to PC+4 like a jump, so the existing flush clears stale instructions |
| [2](#stage-2-waiting-for-the-i-cache) | Hold F/D/E (not M/W) until the i-cache is flushed |
| [3](#stage-3-the-i-cache) | `icache.sv` reuses the direct-mapped `data_cache`; the hazard unit handles a 1-cycle miss |
| [4](#stage-4-testing) | Unit test 6/6, `fencei.s` and all 19 CPU programs pass, boot test passes |
| [5](#stage-5-fixing-the-pdf-test) | `pdf` failed because its samples were never loaded; fixed in its own PR |

## Block diagram

![Zifencei block diagram](image/fencei_block_diagram.png)

How `fence.i` moves through the pipeline: decode sets `FenceI_D`, Execute reuses the jump path to redirect to PC+4, the hazard unit holds F/D/E until the i-cache reports `ICacheFlushDone`, and the bottom row shows the cycle-by-cycle sequence.

## Stage 1: Decode and reuse the jump path

`fence.i` is `0x0000100F` (opcode `0001111`, `funct3 = 001`). The control unit gives a new `FenceI` signal, carried to Execute by `pipe_DE`.

Instead of new flush logic, `fence.i` is treated as a jump to its own PC+4 in `top.sv`, and the hazard unit's existing redirect flush clears D and E:

```systemverilog
.Jump   (Jump_E || FenceI_E),                                  //fence.i redirects like a jump
assign PCTarget_E = FenceI_E ? PCPlus4_E : PC_E + ImmExt_E;    //fence.i refetches PC+4
```

The target must be PC+4: the immediate of `fence.i` is 0, so `PC_E + ImmExt_E` would jump back to the `fence.i` forever.

## Stage 2: Waiting for the i-cache

```systemverilog
assign fencei_wait = FenceI_E && !ICacheFlushDone;
assign Stall_D = CacheStall || fencei_wait || (load_use && !redirect);
assign Stall_E = CacheStall || fencei_wait;
assign Flush_D = (!CacheStall && !fencei_wait && redirect) || (ICacheMiss && !Stall_D);
assign Flush_E = !CacheStall && !fencei_wait && (redirect || load_use);
```

- F, D and E are held but M and W are not, so older stores can finish.
- Flushes are blocked while waiting, otherwise `fence.i` would flush itself out of Execute too early.
- A `fence.i` that is itself flushed (e.g. behind a taken branch) is cleared in `pipe_DE`, so it never fires.

![fence.i waveform](image/fencei_wave.png)

*The first `fence.i` in `fencei.s`. `FenceI_E` is high for 2 cycles (20-24 ps): `Stall_F` / `Stall_E` hold for 1 cycle while the i-cache invalidates, then `PCSrc_E = 1` redirects to PC+4. At about 28 ps `PCSrc_E = 2` is the `jalr` into the newly written routine, and `a0` changes when it returns (part 1 expects `0x100`). Later `Stall_F` pulses are i-cache misses.*

## Stage 3: The i-cache

`icache.sv` reuses the tested direct-mapped `data_cache` unchanged (64 lines, 1 word each). The wrapper only chooses its inputs:

| `data_cache` port | Connected to | Why |
|---|---|---|
| `rst` | `rst \|\| Flush` | Reset already clears every valid bit, so `fence.i` reuses it |
| `Addr` | `PC` | Fetch address |
| `MemRead` | `cacheable && !Flush` | Boot ROM isn't cached; no fills during `fence.i` |
| `MemWrite`, `WriteData`, `ByteEn` | `0` | Read-only |
| `ReadData` / `Stall` | `Instr` / `Miss` | To the IFU and hazard unit |

A miss costs 1 cycle, and `FlushDone` goes high the cycle after `Flush`. No fills during `Flush` matters: the store just before `fence.i` is still in Memory, so a fill then could bring the old instruction back.

On a miss the hazard unit holds the PC and puts a bubble into Decode:

```systemverilog
assign Stall_F = Stall_D || (ICacheMiss && !redirect);
assign Flush_D = (!CacheStall && !fencei_wait && redirect) || (ICacheMiss && !Stall_D);
```

- **`Stall_D` can't just be `Stall_F`.** On a miss Fetch has no instruction, so holding Decode would let the Decode instruction run twice.
- `&& !Stall_D`: on a miss plus a load-use stall, Decode keeps its instruction.
- `&& !redirect`: on a taken branch the missing instruction is on the wrong path, so the PC goes to the target.

With the i-cache, the boot ROM now needs a `fence.i` before jumping to OpenSBI (the ROM grows from 176 to 180 bytes).

## Stage 4: Testing

**Unit test** (`bash tests/tb/fencei/run_fencei_tb.sh`): wraps `control_unit`, `hazard_unit` and an i-cache model with a fixed 2-cycle flush, and checks every stall and flush signal cycle by cycle.

![fence.i unit test: 6 passed](image/fencei_unit_tb.png)

**Test summary:**

- `fence.i` is decoded correctly, and similar instructions (`fence`, `slli`, `nop`) are not.
- While it waits for the i-cache, the front of the pipeline is held but older stores keep going.
- Afterwards the PC is redirected and stale instructions are flushed, also for two `fence.i`s in a row.

**CPU test** (`tests/asm/fencei.s`): each part writes code with `sw`, runs `fence.i`, then jumps to it.

1. Write `addi a0, zero, 0x100; ret` at `0x2000` and call it → `0x100`.
2. Overwrite its first instruction with `addi a0, a0, 0x20`, `fence.i`, call again → `0x120`.
3. Overwrite the instruction right after the `fence.i` itself. It was already fetched, so only a working flush runs the new one → `0x124`.

Pass is `a0 = 0xF1`; part *n* failing gives `0xBADn`. With `RISCV_PREFIX=riscv64-elf- bash tests/run_top_tb.sh 0`, all 19 programs pass and `fencei` takes 91 cycles.

![run_top_tb: all 19 runs passed](image/run_top_tb.png)

**Test summary:**

- Every program in `tests/asm/` runs on the whole CPU and passes only if `a0` ends with the expected value within its cycle limit.
- `fencei` checks that code written to RAM runs the new version after `fence.i`.

![Boot test: both versions pass](image/boot_tb.png)

**Test summary:**

- Runs the boot ROM with the fake OpenSBI, fake kernel and device tree in flash, with and without the data cache.
- Passes only if the kernel runs from RAM and ends with `a0 = 0xB007`.

## Stage 5: Fixing the `pdf` test

**Problem: `pdf` gave `a0 = 0xC8` instead of `0x3C03`.** It reads samples from `0x10000`, but nothing loaded `gaussian.mem` into RAM, so every sample was 0.

Fixed: `run_top_tb.sh` turns `gaussian.mem` into a word file at `0x10000` and passes it with `+flash=` for `pdf` only. This went into main in its own PR (`fix/pdf-data`).
