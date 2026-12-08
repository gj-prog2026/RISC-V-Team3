# Cache and LSU Development Log (Bertha)

The data cache for the Memory stage and the load/store unit (LSU) in front of it. The cache was built in three versions with the same total size (64 words) so they can be compared: direct-mapped, 2-way with 1-word blocks, and 2-way with 4-word blocks. All three are write-through and no-write-allocate. The LSU does all the byte and halfword work, so the cache only stores aligned 32-bit words, and it raises `stall` when it can't answer in the same cycle. The 2-way 4-word version (`tw4_cache_top`) is the one used in the CPU.

| Stage | Summary |
|-------|---------|
| [1](#stage-1-main-memory-for-1-word-blocks) | Cut `main_memory.sv` down to a 32-bit port; fixed a dangling `else` and `mem_ready` stuck high |
| [2](#stage-2-file-structure-and-first-diagram) | Split into cache, LSU and top; worked out the address split |
| [3](#stage-3-one-lsu-for-loads-and-stores) | One LSU for both loads and stores |
| [4](#stage-4-fill-and-fsm) | Fill must write V, Tag and Data; 3-state write-through FSM |
| [5](#stage-5-write-port-muxes) | Write-port muxes for store hit vs fill |
| [6](#stage-6-rtl-and-cache-testing) | Wrote the RTL; fixed `mem_ready` reset and a write hang; 17/17 pass |
| [7](#stage-7-lsu-testbench) | LSU tested on its own; 120/120 pass |
| [8](#stage-8-lsu--cache--memory-together) | Everything together through `cache_top`; 15/15 pass |
| [9](#stage-9-2-way-b--1) | 2-way with one LRU bit per set; both testbenches pass |
| [10](#stage-10-2-way-with-4-word-blocks) | 2-way with 4-word blocks, refilled word by word; both testbenches pass |

![Simple overview](images/simple_overview.png)

## Stage 1: Main memory for 1-word blocks

The `main_memory.sv` I had used a 128-bit port for 4-word blocks. For 1-word blocks I cut it to one 32-bit word per access and added `byte_en`, so stores only write the bytes they need.

**Errors**

- **Wrong branch taken on writes.** Missing `begin`/`end` made the `else` attach to the inner `if`. Fixed by adding `begin`/`end`.
- **`mem_ready` stuck high.** It was set but never cleared. Fixed by defaulting it to 0 every cycle, so it pulses for one cycle.

The cache FSM owns the handshake: it holds `mem_req`, `mem_addr` and `mem_wdata` steady until `mem_ready`.

## Stage 2: File structure and first diagram

Split into `data_cache.sv` (arrays, hit logic, FSM), `lsu.sv` and `cache_top.sv`. No LRU module: direct-mapped has only one place each address can go.

Address split: 64 sets → 6 set bits, 4 bytes per word → 2 offset bits, the rest is tag. The arrays never use `addr[1:0]`, only the LSU does.

## Stage 3: One LSU for loads and stores

At first I drew separate load and store blocks. One LSU between the CPU and the cache can do both: on the way in it builds `byte_en` and lines up the store data, on the way out it shifts and extends the loaded word.

- **Stores:** `byte_en` = mask shifted left by `addr[1:0]` (`sb` `0001`, `sh` `0011`, `sw` `1111`), and `rs2` copied into every byte lane.
- **Loads:** the word shifted right by `addr[1:0] * 8`, then sign-extended (`lb`, `lh`) or zero-extended (`lbu`, `lhu`).

![LSU diagram](images/LSU_diagram_direct_2way.png)

## Stage 4: Fill and FSM

**Error: fill only wrote Data.** Then V and Tag never change, so the same address misses forever. Fixed: a fill writes V = 1, Tag and Data together.

Write-through, no-write-allocate means no dirty bit and no write-back on eviction, so the FSM only needs three states:

![Direct-mapped FSM](images/dm_cache/fsm_direct_mapping.png)

| From | Condition | To | Action |
|---|---|---|---|
| IDLE | read miss | READ_MISS | `mem_req = 1` |
| IDLE | store | WRITE | `mem_req = 1`, `mem_wr = 1` |
| READ_MISS | `mem_ready` | IDLE | fill |
| WRITE | `mem_ready` | IDLE | store done |

## Stage 5: Write-port muxes

A store hit and a fill can both write the arrays, so the write data and `byte_en` go through a mux selected by `fill`. A fill writes all 4 bytes; a store hit uses the LSU's `byte_en`.

![Direct-mapped cache, b = 1](images/dm_cache/direct_mapping_diagram.png)

## Stage 6: RTL and cache testing

Wrote `data_cache.sv`, `cache_top.sv` and `lsu.sv` in `rtl/Cache/directmap/`. Two changes from the diagram:

- On a fill, the load data comes straight from memory, so the load finishes in the fill cycle.
- Stall became `((state != IDLE) && !mem_ready) || (state == IDLE && ((rd_en && !hit) || wr_en))`. The first version stayed high one cycle too long.

**Errors**

- **`mem_ready` was X at the start.** `main_memory.sv` had no reset. Added one.
- **Writes would hang.** `mem_ready` was only set for reads, so the FSM waited in WRITE forever. Caught in review.

```bash
bash tests/tb/Cache_LSU/run_dm_cache_tb.sh
```

![Cache testbench passing](images/dm_cache/dm_cache_tb_pass.png)

**Test summary:**

- Cache + memory without the LSU, checking both the data and how many cycles each access stalls.
- Read miss then hit, store hit and miss (no allocate), a conflict miss, byte writes and reset.
- 10,000 random loads and stores against a C++ copy of memory. All 17 checks pass.

## Stage 7: LSU testbench

Tested the LSU on its own first, so a later failure in `cache_top` can't be the byte shifting or sign extension.

```bash
bash tests/tb/Cache_LSU/run_lsu_tb.sh
```

![LSU testbench passing](images/lsu_tb_pass.png)

**Test summary:**

- Directed tests of every load and store type (`lb`, `lh`, `lw`, `lbu`, `lhu`, `sb`, `sh`, `sw`).
- Checks `byte_en`, the store data lanes and the aligned, sign- or zero-extended load data. 120/120 pass.

## Stage 8: LSU + cache + memory together

Then I tested the LSU, cache and memory together, driving the CPU-side signals.

```bash
bash tests/tb/Cache_LSU/run_cache_top_tb.sh
```

![cache_top testbench passing](images/dm_cache/cache_top_tb_pass.png)

**Test summary:**

- The whole path from the CPU's side: a store goes through the cache to memory and comes back out of a load.
- `sw` / `lw` miss then hit; `sb` into each byte then `lw` / `lb` / `lbu`; `sh` into both halves then `lw` / `lh` / `lhu`.
- A store hit only changes its own byte, and two addresses in the same set evict each other. All 15 pass.

## Stage 9: 2-way, b = 1

Made the cache 2-way to cut conflict misses, keeping 64 words: 32 sets × 2 ways. The tag grows by one bit to `[31:7]`, and the set is `[6:2]`.

![2-way block diagram](images/tw_cache/two_way_diagram.png)

- **Same:** the LSU, main memory and the FSM.
- **Two of everything in the cache:** two V / Tag / Data arrays, `hit = hit0 | hit1`, and the read data picked by which way hit.
- **One LRU bit per set**, pointing at the way to replace next. A fill writes that way; a store hit writes the way that hit (only in IDLE, so it isn't written twice).

![LRU diagram](images/lru_diagram_2ways.png)

The LRU bit changes on a hit or a finished fill: the way that wasn't just used becomes LRU. Files are in `rtl/Cache/twoway/` with a `tw_` prefix.

**Error: leftovers from the direct-mapped copy.** Old array names, a reset loop to 64 and a 24-bit tag. Fixed each one.

```bash
bash tests/tb/Cache_LSU/run_tw_cache_tb.sh
bash tests/tb/Cache_LSU/run_tw_cache_top_tb.sh
```

![2-way cache testbench passing](images/tw_cache/tw_cache_tb_pass.png)

**Test summary:**

- Two tags in the same set both stay cached (they would evict each other in direct-mapped).
- LRU eviction picks the right way, and a store hit counts as a use. A store hit in one way doesn't touch the other.
- A random test against a 2-way LRU model: 0 data and 0 hit/miss mismatches.

![2-way cache_top testbench passing](images/tw_cache/tw_cache_top_tb_pass.png)

**Test summary:**

- Every load and store type on both ways of one set, including an eviction, with the written data still in memory afterwards.
- A random test of every load and store type against a byte model.

## Stage 10: 2-way with 4-word blocks

4-word blocks for spatial locality, still 64 words: 8 sets × 2 ways × 4 words. Tag `[31:7]`, set `[6:4]`, word `[3:2]`.

![2-way, 4-word block diagram](images/tw4_cache/two_way_four_block_diagram.png)

Main memory keeps its 32-bit port, so a miss fetches the block one word at a time with a counter:

```
mem_addr = {addr[31:4], cnt, 2'b00}     // cnt = 0..3
```

V, Tag and LRU are only set after the 4th word, and `stall` stays high until then, so the CPU never sees half a block. A read miss stalls 9 cycles instead of 2.

![2-way, 4-word FSM](images/tw4_cache/fsm_twoway4.png)

Files are in `rtl/Cache/twoway4/` with a `tw4_` prefix. Later, `tw4_cache_top` moved its memory out to the arbiter (see the [SDRAM log](../SDRAM/sdram.md)), so its testbench now adds the memory in a small wrapper.

```bash
bash tests/tb/Cache_LSU/run_tw4_cache_tb.sh
bash tests/tb/Cache_LSU/run_tw4_cache_top_tb.sh
```

![2-way 4-word cache testbench passing](images/tw4_cache/tw4_cache_tb_pass.png)

**Test summary:**

- One miss brings in the whole block, so the other 3 words hit.
- Two tags in one set, LRU eviction, and a hit changing which way gets evicted.
- Store hits only change their own word, store misses don't allocate, and reset clears the cache. 0 failed.

![2-way 4-word cache_top testbench passing](images/tw4_cache/tw4_cache_top_tb_pass.png)

**Test summary:**

- Loads across a block, and a byte load that misses in the middle of a block.
- `sb` / `sh` into cached words, and sub-word stores in both ways of one set.
- A random test against a byte model. All pass.

## Comparison

| | Direct-mapped | 2-way, b = 1 | 2-way, b = 4 |
|---|---|---|---|
| Sets × ways × words | 64 × 1 × 1 | 32 × 2 × 1 | 8 × 2 × 4 |
| Tag / set / word | `[31:8]` / `[7:2]` / – | `[31:7]` / `[6:2]` / – | `[31:7]` / `[6:4]` / `[3:2]` |
| Replacement | none | 1 LRU bit per set | 1 LRU bit per set |
| Read miss | 1 memory access | 1 memory access | 4 memory accesses |
| RTL | `rtl/Cache/directmap/` | `rtl/Cache/twoway/` | `rtl/Cache/twoway4/` |

All three tops have the same ports: `alu_result`, `rs2data`, `funct3`, `rd_en`, `wr_en` in, and `load_data` and `stall` out.
