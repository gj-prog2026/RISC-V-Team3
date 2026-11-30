# Extension A (Atomics)

This section covers the RV32A atomic instructions (`lr.w`, `sc.w` and the nine `amo*.w`), how they fit into the pipeline next to the 2-way 4-word cache, and how they were tested.

| File | Description |
|---|---|
| `rtl/extensiona/amo_alu.sv` | Computes the new memory value from the old value, `rs2` and `funct5` |
| `rtl/extensiona/amo_fsm.sv` | Read then write sequence for an AMO, stalls the pipeline for the read |
| `rtl/extensiona/lrsc.sv` | LR/SC reservation register, gives `sc_pass` |
| `rtl/extensiona/amo_mux.sv` | Picks the cache write enable, cache write data and the value for `rd` |
| `rtl/control_unit.sv` | New `funct5` input, new `lr` / `sc` / `amo` outputs, `ImmSrc = 101` |
| `rtl/sign_extend.sv` | `ImmSrc = 101` gives `ImmExt = 0` |
| `rtl/pipe_DE.sv`, `rtl/pipe_EM.sv` | Carry `funct5`, `LR`, `SC`, `AMO` from Decode to Memory |
| `rtl/top.sv` | Wires the four new modules into the Memory stage |
| `tb/extensiona/` | Testbenches for `amo_fsm` and `amo_mux` <!-- TODO: exact file names --> |

The cache (`tw4_cache_top`) is not changed.

---

## Instructions

All atomics use opcode `0101111` and `funct3 = 010` (word). `funct5 = Instr[31:27]` picks the operation. `aq` / `rl` (bits 26, 25) are ignored: a single in-order core already does every memory access in program order.

```
[ funct5 | aq | rl |  rs2  |  rs1  | 010  |  rd   | 0101111 ]
```

| Instruction | `funct5` | Memory gets | `rd` gets |
|---|---|---|---|
| `lr.w` | `00010` | (read only), sets reservation | `M[rs1]` |
| `sc.w` | `00011` | `rs2` if reservation matches | `0` = success, `1` = fail |
| `amoswap.w` | `00001` | `rs2` | old `M[rs1]` |
| `amoadd.w` | `00000` | old + `rs2` | old `M[rs1]` |
| `amoxor.w` | `00100` | old ^ `rs2` | old `M[rs1]` |
| `amoand.w` | `01100` | old & `rs2` | old `M[rs1]` |
| `amoor.w` | `01000` | old \| `rs2` | old `M[rs1]` |
| `amomin.w` | `10000` | signed min | old `M[rs1]` |
| `amomax.w` | `10100` | signed max | old `M[rs1]` |
| `amominu.w` | `11000` | unsigned min | old `M[rs1]` |
| `amomaxu.w` | `11100` | unsigned max | old `M[rs1]` |

Two easy mistakes: `sc.w` writes **0 on success**, and an AMO puts the **old** value in `rd`, not the new one.

---

## Datapath changes

<a href="images/atomics_lsu_diagram.png"><img src="images/atomics_lsu_diagram.png" alt="Atomics block diagram" width="100%"></a>

*Planning diagram. In the final RTL the FSM, reservation, `amo_alu` and muxes are separate modules in `top.sv` next to `tw4_cache_top`, not inside the LSU, and `old_q` is called `old_val`.*

### Decode

- The control unit gets `funct5 = Instr_D[31:27]` and gives `lr`, `sc`, `amo` (one-hot, all 0 for non-atomics).
- New `ImmSrc = 101`: `ImmExt = 0`. The address is `rs1 + 0`, so the ALU needs no change. `ImmSrc = 000` (I-type) can't be used, because bits `[31:20]` of an atomic are `funct5` / `aq` / `rl` / `rs2`, not an immediate.
- `funct5`, `LR`, `SC`, `AMO` go through `pipe_DE` and `pipe_EM` to Memory.

### Memory

| Module | Inputs | Outputs | Job |
|---|---|---|---|
| `amo_fsm` | `amo`, `rd_data`, `cache_stall` | `stall`, `amo_we`, `old_val` | Read the word, save it in `old_val`, then raise `amo_we` for the write |
| `amo_alu` | `old_val`, `rs2`, `funct5` | `new_val` | Combinational, one case per `funct5` |
| `lrsc` | `lr`, `sc`, `we`, `addr`, `stall` | `sc_pass` | Reservation (valid + address). `lr` sets it, `sc` checks and clears it. Only changes when `stall` is low |
| `amo_mux` | `mem_write`, `amo`, `sc`, `sc_pass`, `amo_we`, `rs2`, `new_val`, `old_val`, `rd_data` | `wr_en`, `wr_data`, `result` | Drives the cache write port and the value that goes to `M/W` |

Cache connections in `top.sv`:

| `tw4_cache_top` port | Connected to |
|---|---|
| `rd_en` | `(ResultSrc_M == 01) \| AMO_M \| LR_M` |
| `wr_en` | `CacheWE_M` (store, AMO write, or SC that passed) |
| `rs2data` | `CacheWD_M` (`rs2` for `sw` / `sc.w`, `new_val` for an AMO) |
| `load_data` | `ReadData_M` → `amo_fsm`, `amo_mux` |

`MemResult_M` from `amo_mux` replaces `ReadData_M` at the `M/W` register, so the result mux is unchanged (`ResultSrc = 01` path).

### How an AMO runs (cache hit)

| Cycle | `amo_fsm` | Cache | Pipeline stall |
|---|---|---|---|
| 1 | READ: `rd_en`, hit, `old_val <= rd_data` | `IDLE` | 1 (`AmoStall`) |
| 2 | WRITE: `amo_we = 1`, `wr_data = new_val` | `IDLE` → `WRITE` | 1 (`CacheStall`) |
| 3 | WRITE | `WRITE`, waiting for memory | 1 (`CacheStall`) |
| 4 | back to idle | `WRITE`, `mem_ready` | 0, AMO moves on with `rd = old_val` |

On a miss, the cache's `READ_MISS` fill cycles come before cycle 1. The read brings the block in, so the write is always a hit.

---

## Design decisions

### Modules in the Memory stage, cache unchanged

An AMO is just a cache read and then a cache write. The four new modules sit next to `tw4_cache_top` in `top.sv` and drive its existing `rd_en` / `wr_en` / `rs2data`, so the tested cache didn't need to be touched.

### One stall signal into the hazard unit

`MemStall = CacheStall | AmoStall` goes into the hazard unit's existing `CacheStall` input. The hazard unit already freezes the pipeline for cache misses, so no new stall logic was needed there.

### Reservation only changes when the access finishes

`lrsc` takes `stall = MemStall`. Without it, an `lr.w` that misses would set the reservation early, and an `sc.w` would clear it before its store finished. `we = MemWrite_M | AmoWE_M` is also passed in.

### One-word reservation

The spec allows a larger reservation set, but one word is the simplest correct choice for a single hart.

### `sc.w` that fails

A failed `sc.w` doesn't write the cache (`wr_en = 0`) and finishes in one cycle with `rd = 1`. A passing `sc.w` is a normal word store and stalls like `sw`.

---

## Testing

### `amo_fsm`

<!-- TODO: list of the 14 checks -->
All 14 checks pass, including a cache miss during the READ state (the FSM waits through the fill and saves the right `old_val`).

![amo_fsm testbench output](images/amo_fsm_tb_pass.png) <!-- TODO: screenshot -->

### `amo_mux`

<!-- TODO: list of the checks -->
All checks pass.

![amo_mux testbench output](images/amo_mux_tb_pass.png) <!-- TODO: screenshot -->

### Full CPU

These tests were run on the teammate's branch `cpu/boot-linux-without-fpu` after merging Extension A and Zifencei into it (see [Merging into `cpu/boot-linux-without-fpu`](#merging-into-cpuboot-linux-without-fpu)).

#### `atomics.s`

`tests/asm/atomics.s` is a whole-CPU test. It checks each of the following and ends with `a0 = 0xA7` when all of them pass:

- `amoadd.w`, `amoswap.w`, `amoor.w`, `amoand.w`
- `amomin.w` / `amomax.w` (signed) and `amominu.w` / `amomaxu.w` (unsigned)
- `lr.w` + `sc.w` that succeeds (`rd = 0`, memory updated)
- `sc.w` that fails (`rd = 1`, memory unchanged)
- a normal `sw` to the reserved address between `lr.w` and `sc.w`, which breaks the reservation so the `sc.w` fails

It is built with `-march=rv32ia_zifencei` and added to `run_top_tb.sh` as `atomics:A7`.

#### `run_top_tb.sh`

All 16 runs pass: every program, with and without the data cache.

| Program | Expected `a0` | Cycles (`DATA_CACHE=0`) | Cycles (`DATA_CACHE=1`) |
|---|---|---|---|
| `core_selfcheck` | `0x600D` | 135 | 152 |
| `addi_bne` | `0xFE` | 1276 | 1276 |
| `li_add` | `0x3E8` | 7 | 7 |
| `lbu_sub` | `0x12C` | 11 | 24 |
| `jal_ret` | `0x35` | 28 | 28 |
| `pdf` | `0x3C03` | 187447 | 232338 |
| `fencei` | `0xF1` | 80 | 93 |
| `atomics` | `0xA7` | 75 | 106 |

`atomics` takes 31 more cycles with the cache, mostly from the cache miss fills and the AMO / `sc.w` writes waiting on memory.

![run_top_tb.sh output](images/top_tb_pass.png)

#### Zifencei unit test

`tests/tb/fencei/` passes 6 of 6: decode of `fence.i`, other instructions not decoded as `fence.i`, no stall without `fence.i`, waits for the i-cache then redirects, waits for an older store too, and back-to-back `fence.i`.

![fence.i testbench output](images/fencei_tb_pass.png)

#### Boot test

`tests/boot/run_boot_tb.sh` (boot ROM → fake SBI → fake kernel with the DTB in flash) passes with both data cache settings:

| Setting | Result | Cycles |
|---|---|---|
| `DATA_CACHE=0` | PASS | 6974 |
| `DATA_CACHE=1` | PASS | 9778 |

![Boot testbench output](images/boot_tb_pass.png)

---

## Merging into `cpu/boot-linux-without-fpu`

The merge of Extension A and Zifencei into the teammate's branch didn't build at first. These are the fixes, made directly on that branch:

| File | Change |
|---|---|
| `rtl/data_mem.sv` | Removed a duplicate `flash_file` / `$readmemh` preload that broke the build |
| `rtl/pipe_EM.sv` | Added `funct5_E/M`, `LR_E/M`, `SC_E/M`, `AMO_E/M`: reset to 0 and passed from E to M. This was the only part of A missing after the merge |
| `tests/run_top_tb.sh` | Added `rtl/extensiona/{amo_alu,amo_fsm,amo_mux,lrsc}.sv` to `SRCS`, the `atomics:A7` program, and `-march=rv32ia_zifencei` |
| `tests/boot/run_boot_tb.sh`, `run_top_vbuddy.sh` | Added the four `rtl/extensiona/` files to `SRCS` |
| `run_f1_vbuddy.sh` | Added the four `rtl/extensiona/` files, plus the directmap `data_cache` and `icache` lines |
| `tests/tb/fencei/fencei_tb_top.sv` | Connected the control unit's `funct5` / `lr` / `sc` / `amo` ports and the hazard unit's `.AmoStall(1'b0)`. It still uses `icache_stub` on purpose, so the test controls how long a flush takes |
| `tests/asm/atomics.s` | New full-CPU atomics test (above) |

---

## How to Run

From the repo root:

```bash
# TODO: run commands for the amo_fsm and amo_mux testbenches
```

Full CPU and boot tests (macOS, see the notes below):

```bash
RISCV_PREFIX=riscv64-elf- bash tests/run_top_tb.sh
bash tests/tb/fencei/run_fencei_tb.sh
RISCV_PREFIX=riscv64-elf- bash tests/boot/run_boot_tb.sh
```

> **macOS with Verilator from conda:** if the build fails with `'std' is not a class, namespace, or enumeration`, add `CXX=/usr/bin/clang++ LINK=/usr/bin/clang++` to the end of the `make` line.

### macOS setup notes

- **Toolchain prefix.** The RISC-V toolchain on the Mac is `riscv64-elf-`, so pass `RISCV_PREFIX=riscv64-elf-` to the run scripts.
- **Verilator.** Miniconda's Verilator failed to compile against the macOS libc++. Switched to Homebrew's Verilator 5.054, with `CPATH` and `LIBRARY_PATH` pointing at `/opt/homebrew`:
  ```bash
  export CPATH=/opt/homebrew/include
  export LIBRARY_PATH=/opt/homebrew/lib
  ```
- **`top_tb.cpp` second test aborted (fixed).** With Verilator 5.054 the second test, `A0StaysAtExpected`, aborted with *"same model has already been added to this trace file"*, because both tests traced models in the same global `VerilatedContext`. At first the tests were run with `GTEST_FILTER=TopTest.ReachesExpectedA0` (the screenshots above still show this). Fixed by giving each test its own `VerilatedContext` in `SetUp` (Verilator 4.200 and newer; older versions keep the shared context). Both tests now run without the filter: all 16 `run_top_tb.sh` runs and both boot runs pass.

---

## Integration Notes

- The hazard unit must treat an atomic like a load (load-use stall), because `rd` is only ready after Memory.
- Never forward `ALUResult_M` for an atomic: it is the address, not the result.
- `WriteData_M` (`rs2`) must be taken after the `rs2` forwarding mux, the same as for `sw`, since `sc.w` and AMOs use it.
- Flush / bubble must clear `LR`, `SC`, `AMO` in `pipe_DE` / `pipe_EM`, the same as `MemWrite`.
- Not done yet: misaligned atomics (`addr[1:0] != 0`) and clearing the reservation on a trap. Both need the trap unit.
