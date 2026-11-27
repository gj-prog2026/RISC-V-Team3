# RISC-V-Team3

## Data Cache

Data cache for the MEM stage, built in three versions with the same total size
(64 words) so their hit rates can be compared:

1. **Direct-mapped, b = 1**: done and tested.
2. **2-way set associative, b = 1** (one LRU bit per set): done and tested.
3. **2-way set associative, 4-word blocks**: done and tested.

All three are write-through and no-write-allocate. A load/store unit (LSU) in
front of the cache handles all byte/halfword work, so the cache only stores and
returns aligned 32-bit words. When it can't answer in the same cycle it raises
`stall` to the hazard unit. The LSU and main memory are the same for every
version.

How it was designed, and the bugs found along the way, are in the
[dev log](../dev_log/Cache_LSU/README.md).

![Simple overview](../images/Cache_LSU/simple_overview.png)

## Comparison

| | Direct-mapped | 2-way, b = 1 | 2-way, b = 4 |
|---|---|---|---|
| Sets × ways × words | 64 × 1 × 1 | 32 × 2 × 1 | 8 × 2 × 4 |
| Tag | `[31:8]` (24 b) | `[31:7]` (25 b) | `[31:7]` (25 b) |
| Set | `[7:2]` (6 b) | `[6:2]` (5 b) | `[6:4]` (3 b) |
| Word in block | none | none | `[3:2]` |
| Replacement | none | 1 LRU bit per set | 1 LRU bit per set |
| Read miss | 1 memory access | 1 memory access | 4 memory accesses (one per word) |
| RTL | `rtl/Cache/directmap/` | `rtl/Cache/twoway/` (`tw_*`) | `rtl/Cache/twoway4/` (`tw4_*`) |

## Direct-mapped cache (b = 1)

![Direct-mapped block diagram](../images/Cache_LSU/dm_cache/direct_mapping_diagram.png)

| Parameter    | Value |
|--------------|-------|
| Sets         | 64, one 32-bit word each (256 B of data) |
| Address      | Tag `[31:8]` (24 b), Set `[7:2]` (6 b), Byte offset `[1:0]` (LSU only) |
| Arrays       | V (1 b), Tag (24 b), Data (32 b) |
| Write policy | Write-through, no-write-allocate, no dirty bit |
| Main memory  | 128 KB, `ram[0:32767]`, word index `MemAddr[16:2]`, `MemReq` / `MemReady` handshake |

```
hit   = V[set] && (Tag[set] == Addr[31:8])
fill  = (state == READ_MISS) && MemReady
Stall = ((state != IDLE) && !MemReady) || (state == IDLE && ((MemRead && !hit) || MemWrite))
```

- Read hit: no stall.
- Read miss: stall until `MemReady`, then fill (V, Tag and Data in one cycle). `ReadData` comes from `MemRData` in that cycle.
- Store (hit or miss): stall until memory has the write. On a hit, only the bytes with `ByteEn = 1` are updated in the cache too.

### FSM

![Direct-mapped FSM](../images/Cache_LSU/dm_cache/fsm_direct_mapping.png)

| From      | Condition         | To        | Action |
|-----------|-------------------|-----------|--------|
| IDLE      | `MemRead && !hit` | READ_MISS | `MemReq = 1`, `MemWr = 0` |
| IDLE      | `MemWrite`        | WRITE     | `MemReq = 1`, `MemWr = 1` |
| READ_MISS | `MemReady`        | IDLE      | `fill = 1` |
| WRITE     | `MemReady`        | IDLE      | store done |

The 2-way (b = 1) cache uses the same FSM.

## 2-way set associative (b = 1)

![2-way block diagram](../images/Cache_LSU/tw_cache/two_way_diagram.png)

Two copies of the V / Tag / Data arrays (one per way), 32 sets each. Main
memory and the LSU are unchanged, and `tw_cache_top` only swaps the module names.

```
hit0     = V0[set] && (Tag0[set] == Addr[31:7])
hit1     = V1[set] && (Tag1[set] == Addr[31:7])
hit      = hit0 | hit1
hit_way  = hit1                      // which way hit
ReadData = hit_way ? Data1[set] : Data0[set]
victim   = lru_q[set]                // way to replace on a miss
```

### LRU

![LRU diagram](../images/Cache_LSU/lru_diagram_2ways.png)

One bit per set, pointing at the way to replace next:

```
lru_we = hit | fill_done
lru_d  = fill_done ? ~victim : ~hit_way
```

- A fill writes the **victim** way, then marks the other way as LRU.
- A store hit writes the **hit way**, only while `state == IDLE`, so the store isn't written twice.
- On a hit, the way that wasn't used becomes LRU.

## 2-way, 4-word blocks

![2-way, 4-word block diagram](../images/Cache_LSU/tw4_cache/two_way_four_block_diagram.png)

8 sets × 2 ways × 4 words (still 64 words). Main memory keeps its 32-bit port,
so a read miss refills the block one word at a time:

```
MemAddr   = {Addr[31:4], cnt, 2'b00}   // cnt = 0..3
fill_done = 4th word written           // V, Tag and LRU set here
```

`Stall` stays high until `fill_done`, so a read miss stalls 9 cycles. The LRU
logic is the same as for b = 1.

![2-way, 4-word FSM](../images/Cache_LSU/tw4_cache/fsm_twoway4.png)

## LSU

![LSU diagram](../images/Cache_LSU/lsu_diagram_direct_2way.png)

- **Stores:** `ByteEn` = mask shifted left by `Addr[1:0]` (SB `0001`, SH `0011`, SW `1111`), `StoreData` = `rs2` copied into every lane.
- **Loads:** `ReadData` shifted right by `Addr[1:0] * 8`, then sign-extended (LB, LH) or zero-extended (LBU, LHU).

## Interface (`cache_top` / `tw_cache_top`)

| Direction | Signal | Notes |
|-----------|--------|-------|
| in  | `clk`, `rst` | |
| in  | `ALUResult[31:0]` | byte address |
| in  | `WriteData[31:0]` | store data |
| in  | `funct3[2:0]` | load/store size and sign |
| in  | `MemRead`, `MemWrite` | high for a load / a store |
| out | `LoadData[31:0]` | aligned and extended |
| out | `Stall` | to the PC and pipeline registers (`CacheStall` in `top.sv`) |

## Files

| Path | What it is |
|------|------------|
| `rtl/Cache/directmap/data_cache.sv`  | Direct-mapped cache: arrays, hit logic, FSM, `stall` |
| `rtl/Cache/directmap/main_memory.sv` | 128 KB memory, 32-bit port, `byte_en` writes |
| `rtl/Cache/directmap/cache_top.sv`   | LSU → cache → memory |
| `rtl/Cache/directmap/lsu.sv`         | Load/store unit |
| `rtl/Cache/twoway/tw_data_cache.sv`, `tw_main_memory.sv`, `tw_lsu.sv`, `tw_cache_top.sv` | 2-way (b = 1) versions |
| `rtl/Cache/twoway4/tw4_data_cache.sv`, `tw4_main_memory.sv`, `tw4_lsu.sv`, `tw4_cache_top.sv` | 2-way, 4-word block versions |
| `tb/Cache_LSU/directmap/dm_cache_tb.cpp`, `dm_cache_tb_top.sv` | Direct-mapped cache + memory testbench |
| `tb/Cache_LSU/lsu_tb.cpp`            | LSU testbench |
| `tb/Cache_LSU/directmap/cache_top_tb.cpp` | Direct-mapped LSU + cache + memory testbench |
| `tb/Cache_LSU/twoway/tw_cache_tb.cpp`, `tw_cache_tb_top.sv` | 2-way cache + memory testbench |
| `tb/Cache_LSU/twoway/tw_cache_top_tb.cpp` | 2-way LSU + cache + memory testbench |
| `tb/Cache_LSU/twoway4/tw4_cache_tb.cpp`, `tw4_cache_tb_top.sv` | 2-way 4-word cache + memory testbench |
| `tb/Cache_LSU/twoway4/tw4_cache_top_tb.cpp` | 2-way 4-word LSU + cache + memory testbench |
| `run_*.sh`                           | Build and run each testbench (from the repo root) |
| `*.pdf`, `make_*.py`                 | Diagrams and the scripts that make them |

## Testing

Run from the repo root.

### Direct-mapped

**Cache + memory** (no LSU):

```
bash run_dm_cache_tb.sh
```

Checks data and stall cycles for read miss/hit, write hit/miss (no allocate),
conflict miss, `sb` / `sh` byte writes, reset, and 10,000 random loads/stores
against a C++ copy of memory. All 17 pass.

![Cache testbench passing](../images/Cache_LSU/dm_cache/dm_cache_tb_pass.png)

**LSU** (on its own):

```
bash run_lsu_tb.sh
```

Directed tests of loads and stores (`lb` / `lh` / `lw` / `lbu` / `lhu` /
`sb` / `sh` / `sw`), checking `byte_en`, `wr_data` and `load_data`. 0 directed
fails, 520/520 pass.

![LSU testbench passing](../images/Cache_LSU/lsu_tb_pass.png)

**LSU + cache + memory** (through `cache_top`):

```
bash run_cache_top_tb.sh
```

15 directed tests: `sw` / `lw` miss then hit,
`sb` into each byte then `lw` / `lb` / `lbu`, `sh` into both halves then
`lw` / `lh` / `lhu`, `sb` to a line that's already cached, and a same-set
conflict (`0x400` / `0x500`). All 15 pass.

![cache_top testbench passing](../images/Cache_LSU/dm_cache/cache_top_tb_pass.png)

### 2-way (b = 1)

**Cache + memory** (no LSU):

```
bash run_tw_cache_tb.sh
```

Checks stall timing, store miss (no write-allocate), cold miss then hit, two
tags in the same set both staying cached, LRU eviction, store hits with byte
enables in each way (without touching the other way), a store hit updating LRU,
a store miss not disturbing the set, and reset. Then a random test against a
reference model of a 2-way LRU cache: 0 data mismatches and 0 hit/miss
mismatches. 0 failed.

![2-way cache testbench passing](../images/Cache_LSU/tw_cache/tw_cache_tb_pass.png)

**LSU + cache + memory** (through `tw_cache_top`):

```
bash run_tw_cache_top_tb.sh
```

`sw` / `lw` miss then hit, `sb` into every byte then `lb` / `lbu`, `sh` into
both halves then `lh` / `lhu`, `sb` / `sh` only writing their own bytes,
sub-word loads and stores on both ways of one set (with an eviction, and the
write-through data still in memory afterwards), then a random test of every
load/store type against a byte model. All tests pass.

![2-way cache_top testbench passing](../images/Cache_LSU/tw_cache/tw_cache_top_tb_pass.png)

### 2-way, 4-word blocks

**Cache + memory** (no LSU):

```
bash run_tw4_cache_tb.sh
```

| Group | What it checks |
|-------|----------------|
| Cold miss, then the rest of the block hits | `lw 0x004` misses, then words 0–3 of that block all hit |
| Different set | `0x018` misses into set 1, set 0's block is still there |
| Two tags in set 0 | `0x080` misses into the other way, both blocks still hit |
| Third tag evicts the LRU way | `0x104` misses, `0x080` kept, `0x000` evicted |
| A hit changes which way gets evicted | after a hit on `0x028`, `0x124` evicts `0x0A0` instead of `0x020` |
| Store hit then reload | store hit takes 2 cycles, new value read back as a hit, neighbour words unchanged, `sh` / `sb` into each way, written data still in memory after eviction |
| Store miss does not allocate | takes 2 cycles, the address is still a miss afterwards, other blocks in the set untouched |
| Reset | `lw 0x008` misses after reset |

Result: 0 failed.

![2-way 4-word cache testbench passing](../images/Cache_LSU/tw4_cache/tw4_cache_tb_pass.png)

**LSU + cache + memory** (through `tw4_cache_top`):

```
bash run_tw4_cache_top_tb.sh
```

| Group | What it checks |
|-------|----------------|
| `sw` / `lw` across one block | `lw 0x108` misses and fetches the block, other words of it hit with the right data |
| Byte load that misses in the middle of a block | `lb 0x20B` miss with sign extension, then `lbu` / `lb` / `lh` / `lhu` on the same block |
| `sb` into each byte of a cached word | `lw` after 4 `sb`, then `lb` / `lbu` on each byte |
| `sh` into both halves | `lw` / `lh` / `lhu`, word next to it unchanged |
| Sub-word stores in both ways of one set | loads from way 0 and way 1, `0x500` miss evicts `0x480` and keeps `0x400`, `sb` went through to memory |
| Random | random mix of loads and stores against a byte model |

Result: ALL TESTS PASSED.

![2-way 4-word cache_top testbench passing](../images/Cache_LSU/tw4_cache/tw4_cache_top_tb_pass.png)

### macOS build notes

The run scripts use `$PWD/` paths. On macOS (conda Verilator) they also pass
`-MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++"` and set `SDKROOT`;
this is inside an `uname` = `Darwin` check, so the same scripts work on Linux.
If linking fails with `V..._ALL.a not found`, conda's `ar` / `ranlib` is being
picked up: run `conda deactivate` first, or add `AR` / `RANLIB` pointing at
`/usr/bin/` to the `MAKEFLAGS`.

## Status

| Part | Status |
|------|--------|
| Diagrams (direct-mapped, 2-way, 2-way 4-word, LRU, LSU) | ✅ Done |
| Direct-mapped RTL + all three testbenches | ✅ Done |
| LSU RTL + testbench | ✅ Done |
| 2-way (b = 1) RTL with LRU | ✅ Done |
| 2-way, 4-word blocks RTL | ✅ Done |
| 2-way (b = 1) testing (cache + memory, and through `tw_cache_top`) | ✅ Done |
| 2-way, 4-word blocks testing (cache + memory, and through `tw4_cache_top`) | ✅ Done |
| Check waveforms for `stall` and the `mem_req` / `mem_ready` handshake | ⬜ To do |
| Compare hit rates of the three designs | ⬜ To do |
| Connect to the pipeline MEM stage and hazard unit, run the reference program | ⬜ To do |
 