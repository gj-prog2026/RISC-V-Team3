# Data Cache

Direct-mapped (b = 1), write-through, no-write-allocate data cache for the MEM
stage. A load/store unit (LSU) in front of it handles all byte/halfword work, so
the cache only stores and returns aligned 32-bit words. When it can't answer in
the same cycle it raises `stall` to the hazard unit.

How it was designed, and the bugs found along the way, are in the
[dev log](<../dev log/Cache and LSU/README.md>).

![Simple overview](../images/Cache/simple_overview.png)

## Design

![Direct-mapped block diagram](../images/Cache/direct_mapping_diagram.png)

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

![Direct-mapped FSM](../images/Cache/FSM_direct_mapping.png)

| From      | Condition       | To        | Action |
|-----------|-----------------|-----------|--------|
| IDLE      | `rd_en && !hit` | READ_MISS | `mem_req = 1`, `mem_wr = 0` |
| IDLE      | `wr_en`         | WRITE     | `mem_req = 1`, `mem_wr = 1` |
| READ_MISS | `mem_ready`     | IDLE      | `fill = 1` |
| WRITE     | `mem_ready`     | IDLE      | store done |

## LSU

![LSU diagram](../images/LSU/LSU_diagram_direct_2way.png)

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
| `rtl/LSU/lsu.sv`                     | Load/store unit |
| `tb/cache/dm_cache_tb.cpp`, `tb/cache/dm_cache_tb_top.sv` | Cache + memory testbench |
| `tb/cache/tb_cache_top.cpp`          | LSU + cache + memory testbench |
| `tb/lsu/tb_lsu.cpp`                  | LSU testbench |
| `run_dm_cache_tb.sh`                 | Build and run the cache testbench |
| `*.pdf`, `make_*.py`                 | Diagrams and the scripts that make them (incl. 2-way, 4-word and LRU) |

## Testing

```
bash run_dm_cache_tb.sh
```

Checks data and stall cycles for read miss/hit, write hit/miss (no allocate),
conflict miss, `sb` / `sh` byte writes, reset, and 10,000 random loads/stores
against a C++ copy of memory. All 17 pass. The LSU and `cache_top` testbenches
pass too.

![Testbench passing](../images/Cache/dm_cache_tb_pass.png)

macOS with conda Verilator: the run script uses
`-MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++"` and sets `SDKROOT`.

## Status

| Part | Status |
|------|--------|
| Diagrams (direct-mapped, 2-way, 4-word, LSU) | ✅ Done |
| Direct-mapped RTL, `main_memory`, `cache_top` | ✅ Done |
| LSU RTL | ✅ Done |
| Testbenches (cache, LSU, `cache_top`) | ✅ Done |
| Check waveforms for `stall` and the `mem_req` / `mem_ready` handshake | ⬜ To do |
| Connect to the pipeline MEM stage and hazard unit, run the reference program | ⬜ To do |
| 2-way set associative (one LRU bit per set), then 4-word blocks, then compare hit rates | ⬜ To do |
