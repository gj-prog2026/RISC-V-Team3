# Pipelined CPU with Cache

[← Previous: pipelined CPU](../pipelined_cpu/pipelined_cpu.md) · [Back to CPU core log](../pipelined_cpu/pipelined_cpu_design_stage.md)

This log covers adding the data cache to the [pipelined CPU](../pipelined_cpu/pipelined_cpu.md). Everything except the Memory stage is the same as in that version (stages, pipeline registers, hazard unit, design decisions), so this page only covers what the cache changes.

`rtl/top.sv` builds this version when `DATA_CACHE = 1` (the default).

The next version, with the FPU connected, will be logged in `pipelined_cpu_with_cache_fpu/`.

| Section | Summary |
|---|---|
| [1](#1-what-changes) | `data_mem` is replaced by `tw4_cache_top` |
| [2](#2-the-cache-in-the-memory-stage) | Ports and cache layout |
| [3](#3-cache-stall) | How a miss freezes the whole pipeline, and why the stall wins over a flush |
| [4](#4-design-decisions) | Why this cache, and where the stall logic lives |
| [5](#5-testing) | Same programs as the no-cache version, and what the stalls cost |
| [6](#6-open-issues) | What still needs doing |

---

## 1. What changes

| | [Pipelined CPU](../pipelined_cpu/pipelined_cpu.md) (`DATA_CACHE = 0`) | Pipelined CPU with cache (`DATA_CACHE = 1`) |
|---|---|---|
| Memory stage | `data_mem` (`g_no_cache.dmem`) | `tw4_cache_top` (`g_cache.dcache`): LSU + 2-way cache + main memory |
| Files | `rtl/data_mem.sv` + `tw4_lsu.sv` | `rtl/Cache/twoway4/` |
| Load / store time | always 1 cycle | 1 cycle on a read hit; longer on a read miss and on every store |
| `CacheStall` | always `0` | from the cache's `Stall` output |

Nothing else in `top.sv` changes. `CacheStall` already goes into the hazard unit in the no-cache version, it's just always `0` there.

---

## 2. The cache in the Memory stage

`tw4_cache_top` has the same ports as `data_mem`, connected the same way:

| Port | Connected to |
|---|---|
| `ALUResult` | `ALUResult_M` |
| `WriteData` | `WriteData_M` |
| `funct3` | `funct3_M` |
| `MemRead` | `ResultSrc_M == 2'b01` |
| `MemWrite` | `MemWrite_M` |
| `LoadData` | `ReadData_M` |
| `Stall` | `CacheStall` |

- **Layout:** 2-way set-associative with 4-word blocks. 8 sets (`Addr[6:4]`), word select `Addr[3:2]`, tag `Addr[31:7]`, one LRU bit per set.
- **Policy:** write-through, no-write-allocate.
- **Main memory:** 128 KB (32768 words) behind the cache. The pipeline never talks to it directly.
- `LoadData` is already aligned and sign/zero-extended by the LSU, as in `data_mem`.

More detail is in the [cache log](../../Cache_LSU/README.md).

---

## 3. Cache stall

The cache raises `Stall`:

- for the whole of a read-miss refill (4 words, one at a time),
- for a write-through store, until main memory answers,
- and in the first cycle a miss or store is seen, before its FSM has changed state.

The cache's `Stall` goes into the hazard unit as `CacheStall`, and the hazard unit turns it into a stall for every stage:

| Signal | Hazard unit output | During a cache stall |
|---|---|---|
| PC | `Stall_F = CacheStall \|\| (load_use && !redirect)` | held |
| `pipe_FD` | `Stall_D = Stall_F` | held |
| `pipe_DE`, `pipe_EM`, `pipe_MW` | `Stall_E`, `Stall_M`, `Stall_W` = `CacheStall` | held |
| `pipe_FD` / `pipe_DE` clear | `Flush_D = !CacheStall && redirect`, `Flush_E = !CacheStall && (redirect \|\| load_use)` | blocked |

`top.sv` only connects these (`en = ~Stall_x`, `clr = Flush_x`).

**A cache stall wins over a flush.** If a branch in Execute is taken while a load in Memory misses, the branch stays in Execute during the stall and still drives `PCSrc_E`. If the flush wasn't blocked, `pipe_FD` and `pipe_DE` would be cleared while the PC is held, and the branch target would be lost. With the flush blocked, it happens on the first cycle after the stall ends, when the PC is allowed to move as well.

The whole pipeline is frozen, not just the stages behind Memory. That means the instruction in Writeback is held as well, so it writes the same value to the register file again in every stall cycle. This is harmless, because it is the same value to the same register.

---

## 4. Design decisions

- **2-way, 4-word-block cache (`tw4_cache_top`) instead of direct-mapped.** All three caches (`cache_top`, `tw_cache_top`, `tw4_cache_top`) have the same ports, so they can be swapped by changing one module name in `top.sv`. The 4-word blocks bring in the next three words on a miss, which suits programs that walk through arrays.
- **Cache stall inside the hazard unit.** At first the cache stall was combined with the hazard unit's outputs in `top.sv`, so the hazard unit could stay the same as its reviewed version while the core was being connected. It was then moved into the hazard unit (a `CacheStall` input and `Stall_E`, `Stall_M`, `Stall_W` outputs), so all stall and flush logic is in one module and `top.sv` only does the wiring.
- **Freeze everything on a stall** instead of only the stages before Memory. It's simpler (one signal to every `en`) and there is no risk of an instruction behind the stall moving forward into a stage that is still busy.

---

## 5. Testing

The same testbench and programs as the [pipelined CPU](../pipelined_cpu/pipelined_cpu.md#6-testing) are used, run with `DATA_CACHE = 1`:

```bash
./tests/run_top_tb.sh 1
```

| Program | Expected `a0` | No cache | With cache | Extra cycles |
|---|---|---|---|---|
| `core_selfcheck` | `0x600D` | 135 | 152 | 17 |
| `addi_bne` | `0xFE` | 1276 | 1276 | 0 (no loads or stores) |
| `li_add` | `0x3E8` | 7 | 7 | 0 (no loads or stores) |
| `lbu_sub` | `0x12C` | 11 | 24 | 13 |
| `jal_ret` | `0x35` | 28 | 28 | 0 (no loads or stores) |

All pass. The extra cycles are cache stalls: `lbu_sub` has two stores and two loads to the same block, so it pays for two write-throughs and one 4-word refill, and the second load is a hit.

`core_selfcheck` checks loads straight after stores and load-use stalls, so it also covers a load-use stall and a cache stall happening together.

![run_top_tb.sh results](images/run_top_tb.png)

---

## 6. Open issues

1. **No test yet has a taken branch in Execute during a cache miss** on purpose. `core_selfcheck` doesn't set up that exact timing, so a test for "stall wins over flush" should be added.
2. **Stores always stall** (write-through). A write buffer would remove most of those stall cycles, if it's worth the extra hardware.
3. The open issues shared with the no-cache version are listed in [pipelined CPU → open issues](../pipelined_cpu/pipelined_cpu.md#8-open-issues).

---

## Next stage

Connect the FPU (`rtl/fpu/`) to this core: an FP register file, FP decode in the control unit, and scoreboard checks in the hazard unit (see the [FPU stage 1 log](../../FPU/stage1_planning/README.md)). That work goes in `pipelined_cpu_with_cache_fpu/pipelined_cpu_with_cache_fpu.md`.
