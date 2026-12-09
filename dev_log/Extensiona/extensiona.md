# Extension A (Atomics) Development Log (Bertha)

RV32A: `lr.w`, `sc.w` and the nine `amo*.w`. Four small modules in the Memory stage do an AMO as a cache read then a cache write, so the tested 2-way 4-word cache (`tw4_cache_top`) didn't change.

| Stage | Summary |
|-------|---------|
| [1](#stage-1-the-instructions) | Encoding and what each instruction writes to memory and `rd` |
| [2](#stage-2-decode) | Control unit decodes `funct5`; new `ImmSrc = 101` gives address `rs1 + 0` |
| [3](#stage-3-memory-stage-modules) | `amo_fsm`, `amo_alu`, `lrsc`, `amo_mux` next to the cache; one combined stall into the hazard unit |
| [4](#stage-4-unit-tests) | One testbench per module: 12 + 14 + 6 + 8 checks, all pass |
| [5](#stage-5-full-cpu-tests) | New `atomics.s`; all CPU programs, the `fence.i` test and the boot test pass |

## Block diagram

![Extension A unit block diagram](images/extensiona_block_diagram.png)

The Extension A unit in the Memory stage: `amo_fsm` runs READ then WRITE for an AMO, `amo_alu` computes the new value, `lrsc` keeps the reservation, and `amo_mux` chooses what goes to `tw4_cache_top` and back to `rd`. `AmoStall` joins `CacheStall` in the hazard unit.

## Stage 1: The instructions

All atomics use opcode `0101111` and `funct3 = 010`; `funct5 = Instr[31:27]` picks the operation. `aq` / `rl` are ignored, because a single in-order core already does memory accesses in order.

| Instruction | `funct5` | Memory gets | `rd` gets |
|---|---|---|---|
| `lr.w` | `00010` | (read only), sets reservation | `M[rs1]` |
| `sc.w` | `00011` | `rs2` if reservation matches | `0` = success, `1` = fail |
| `amoswap.w` | `00001` | `rs2` | old `M[rs1]` |
| `amoadd.w` | `00000` | old + `rs2` | old |
| `amoxor.w` | `00100` | old ^ `rs2` | old |
| `amoand.w` | `01100` | old & `rs2` | old |
| `amoor.w` | `01000` | old \| `rs2` | old |
| `amomin.w` / `amomax.w` | `10000` / `10100` | signed min / max | old |
| `amominu.w` / `amomaxu.w` | `11000` / `11100` | unsigned min / max | old |

Two easy mistakes: `sc.w` writes **0 on success**, and an AMO puts the **old** value in `rd`.

## Stage 2: Decode

- The control unit takes `funct5` and gives one-hot `lr`, `sc`, `amo`, carried through `pipe_DE` and `pipe_EM` to Memory.
- **New `ImmSrc = 101` gives `ImmExt = 0`**, so the address is `rs1 + 0` and the ALU doesn't change. I-type can't be used, because bits `[31:20]` of an atomic are `funct5` / `aq` / `rl` / `rs2`, not an immediate.

## Stage 3: Memory stage modules

| Module (`rtl/extensiona/`) | Job |
|---|---|
| `amo_fsm` | Read the word, save it in `old_val`, then raise `amo_we` for the write. Stalls during the read |
| `amo_alu` | `new_val` from `old_val`, `rs2` and `funct5` |
| `lrsc` | Reservation (valid + word address). `lr` sets it; `sc`, or a store to that word, clears it. Gives `sc_pass` |
| `amo_mux` | Picks the cache write enable, write data and the value for `rd` |

An AMO on a cache hit:

| Cycle | `amo_fsm` | Cache | Stall |
|---|---|---|---|
| 1 | READ: `old_val <= rd_data` | `IDLE` | `AmoStall` |
| 2 | WRITE: `amo_we = 1`, `wr_data = new_val` | `IDLE` → `WRITE` | `CacheStall` |
| 3 | WRITE | waiting for memory | `CacheStall` |
| 4 | idle | `mem_ready` | none, `rd = old_val` |

On a miss the fill comes first, so the write is always a hit.

Decisions:

- **One stall signal.** `MemStall = CacheStall | AmoStall` goes into the hazard unit's existing cache-stall input, so no new stall logic.
- **Reservation only changes when the access finishes.** Otherwise an `lr.w` that misses would set it early, and an `sc.w` would clear it before its store finished.
- **One-word reservation**, the simplest correct choice for one hart.
- **A failed `sc.w`** doesn't write and finishes in one cycle with `rd = 1`.

## Stage 4: Unit tests

```bash
bash tests/extensiona/run_amo_alu_tb.sh
bash tests/extensiona/run_amo_fsm_tb.sh
bash tests/extensiona/run_amo_mux_tb.sh
bash tests/extensiona/run_lrsc_tb.sh
```

```
amo_alu: ALL PASSED: 0 failure(s)
amo_fsm: ALL PASSED: 0 failed
amo_mux: ALL PASSED: 0 failed
lrsc:    ALL PASSED: 0 failure(s)
```

**Test summary:**

- **`amo_alu` (12):** every operation, plus add wrapping and signed vs unsigned min / max.
- **`amo_fsm` (14):** three AMOs in a row go read → write → idle and save the right old value, including one with a cache miss during the read.
- **`amo_mux` (6):** load, store, AMO read and write, `sc.w` pass (`rd = 0`, writes) and fail (`rd = 1`, no write).
- **`lrsc` (8):** `sc.w` only passes after an `lr.w` to the same word; a store to that word breaks it; an `lr.w` during a stall is ignored.

## Stage 5: Full CPU tests

`tests/asm/atomics.s` ends with `a0 = 0xA7` if every AMO works, an `lr.w` + `sc.w` succeeds, an `sc.w` with no reservation fails, and a `sw` between `lr.w` and `sc.w` breaks the reservation.

```bash
RISCV_PREFIX=riscv64-elf- bash tests/run_top_tb.sh
bash tests/tb/fencei/run_fencei_tb.sh
RISCV_PREFIX=riscv64-elf- bash tests/boot/run_boot_tb.sh
```

![run_top_tb.sh output](images/top_tb_pass.png)

**Test summary:**

- Every program in `tests/asm/` runs on the whole CPU, with and without the data cache, and passes only if `a0` ends with the expected value.
- `atomics` passes in 75 cycles without the cache and 106 with it.

![fence.i testbench output](images/fencei_tb_pass.png)

**Test summary:**

- The `fence.i` unit test still passes 6/6 with the new atomics ports on the control unit and hazard unit.

![Boot testbench output](images/boot_tb_pass.png)

**Test summary:**

- The boot ROM still boots the fake OpenSBI and kernel to `a0 = 0xB007`, with and without the data cache.

