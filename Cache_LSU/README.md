# Data Cache

Direct-mapped (b = 1), write-through, no-write-allocate data cache for the MEM
stage. A load/store unit (LSU) in front of it handles all byte/halfword work, so
the cache only stores and returns aligned 32-bit words. When it can't answer in
the same cycle it raises `stall` to the hazard unit.

How it was designed, and the bugs found along the way, are in the
[dev log](<../dev_log/Cache_LSU/README.md>).

![Simple overview](../images/Cache_LSU/simple_overview.png)

## Design

![Direct-mapped block diagram](../images/Cache_LSU/direct_mapping_diagram.png)

| Parameter    | Value |
|--------------|-------|
| Sets         | 64, one 32-bit word each (256 B of data) |
| Address      | Tag `[31:8]` (24 b), Set `[7:2]` (6 b), Byte offset `[1:0]` (LSU only) |
| Arrays       | V (1 b), Tag (24 b), Data (32 b) |
| Write policy | Write-through, no-write-allocate, no dirty bit |
| Main memory  | 128 KB, `ram[0:32767]`, word index `mem_addr[16:2]`, `mem_req` / `mem_ready` handshake |

```
hit   = V[set] && (Tag[set] == addr[31:8])
fill  = (state == READ_MISS) && mem_ready
stall = ((state != IDLE) && !mem_ready) || (state == IDLE && ((rd_en && !hit) || wr_en))
```

- Read hit: no stall.
- Read miss: stall until `mem_ready`, then fill (V, Tag and Data in one cycle). `rd_data` comes from `mem_rdata` in that cycle.
- Store (hit or miss): stall until memory has the write. On a hit, only the bytes with `byte_en = 1` are updated in the cache too.

### FSM

![Direct-mapped FSM](../images/Cache_LSU/FSM_direct_mapping.png)

| From      | Condition       | To        | Action |
|-----------|-----------------|-----------|--------|
| IDLE      | `rd_en && !hit` | READ_MISS | `mem_req = 1`, `mem_wr = 0` |
| IDLE      | `wr_en`         | WRITE     | `mem_req = 1`, `mem_wr = 1` |
| READ_MISS | `mem_ready`     | IDLE      | `fill = 1` |
| WRITE     | `mem_ready`     | IDLE      | store done |

## LSU

![LSU diagram](../images/Cache_LSU/LSU_diagram_direct_2way.png)

- **Stores:** `byte_en` = mask shifted left by `addr[1:0]` (SB `0001`, SH `0011`, SW `1111`), `wr_data` = `rs2` copied into every lane.
- **Loads:** `rd_data` shifted right by `addr[1:0] * 8`, then sign-extended (LB, LH) or zero-extended (LBU, LHU).

## Interface (`cache_top`)

| Direction | Signal | Notes |
|-----------|--------|-------|
| in  | `clk`, `rst` | |
| in  | `alu_result[31:0]` | byte address |
| in  | `rs2data[31:0]` | store data |
| in  | `funct3[2:0]` | load/store size and sign |
| in  | `rd_en`, `wr_en` | MemRead, MemWrite |
| out | `load_data[31:0]` | aligned and extended |
| out | `stall` | to hazard unit |

## Files

| Path | What it is |
|------|------------|
| `rtl/Cache/directmap/data_cache.sv`  | Cache: arrays, hit logic, FSM, `stall` |
| `rtl/Cache/directmap/main_memory.sv` | 128 KB memory, 32-bit port, `byte_en` writes |
| `rtl/Cache/directmap/cache_top.sv`   | LSU → cache → memory |
| `rtl/Cache/directmap/lsu.sv`         | Load/store unit |
| `tb/Cache_LSU/dm_cache_tb.cpp`, `tb/Cache_LSU/dm_cache_tb_top.sv` | Cache + memory testbench |
| `tb/Cache_LSU/lsu_tb.cpp`            | LSU testbench |
| `tb/Cache_LSU/cache_top_tb.cpp`      | LSU + cache + memory testbench |
| `run_dm_cache_tb.sh`, `run_lsu_tb.sh`, `run_cache_top_tb.sh` | Build and run the testbenches (from the repo root) |
| `*.pdf`, `make_*.py`                 | Diagrams and the scripts that make them (incl. 2-way, 4-word and LRU) |

## Testing

Run from the repo root.

**Cache + memory** (no LSU):

```
bash run_dm_cache_tb.sh
```

Checks data and stall cycles for read miss/hit, write hit/miss (no allocate),
conflict miss, `sb` / `sh` byte writes, reset, and 10,000 random loads/stores
against a C++ copy of memory. All 17 pass.

![Cache testbench passing](../images/Cache_LSU/dm_cache_tb_pass.png)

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

15 directed tests with hand-worked expected values: `sw` / `lw` miss then hit,
`sb` into each byte then `lw` / `lb` / `lbu`, `sh` into both halves then
`lw` / `lh` / `lhu`, `sb` to a line that's already cached, and a same-set
conflict (`0x400` / `0x500`). All 15 pass.

![cache_top testbench passing](../images/Cache_LSU/cache_top_tb_pass.png)

The run scripts use `$PWD/` paths. On macOS (conda Verilator) they also pass
`-MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++"` and set `SDKROOT`;
this is inside `if [[ "$(uname)" == "Darwin" ]]`, so the same scripts work on Linux.

## Status

| Part | Status |
|------|--------|
| Diagrams (direct-mapped, 2-way, 4-word, LSU) | ✅ Done |
| Direct-mapped RTL, `main_memory`, `cache_top` | ✅ Done |
| LSU RTL | ✅ Done |
| Cache + memory testbench | ✅ Done |
| LSU testbench | ✅ Done |
| `cache_top` testbench (LSU + cache + memory together) | ✅ Done |
| Check waveforms for `stall` and the `mem_req` / `mem_ready` handshake | ⬜ To do |
| Connect to the pipeline MEM stage and hazard unit, run the reference program | ⬜ To do |
| 2-way set associative (one LRU bit per set), then 4-word blocks, then compare hit rates | ⬜ To do |
