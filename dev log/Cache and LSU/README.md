# Cache and LSU Development Log

[← Back to cache README](../../data_cache/README.md)

Direct-mapped data cache (b = 1) and LSU, by Bertha. Each stage records what was designed or written, the mistakes found along the way, how they were fixed, and the result. Images are in `images/Cache/` and `images/LSU/`.

![Simple overview](../../images/Cache/simple_overview.png)

| Stage | Summary |
|-------|---------|
| [1](#cache-stage-1-main-memory-for-1-word-blocks) | `main_memory.sv` with a 32-bit word port, `byte_en` byte-lane writes and a `mem_req` / `mem_ready` handshake; fixed a dangling `else` and `mem_ready` stuck high |
| [2](#cache-stage-2-file-structure-and-first-diagram) | File split (`data_cache.sv`, `lsu.sv`, `cache_top.sv`) and the first diagram: Tag / Set / offset split, V / Tag / Data arrays, comparator + AND for hit |
| [3](#cache-stage-3-lsu-between-cpu-and-cache) | One LSU between CPU and cache: `byte_en` and shifted `wr_data` for stores, extract and sign/zero extend for loads |
| [4](#cache-stage-4-write-enable-fill-and-fsm) | Write enable, fill writes V + Tag + Data, write-through FSM (IDLE / READ_MISS / WRITE), stall logic and `address[31:0]` into the FSM |
| [5](#cache-stage-5-write-port-muxes-and-completed-diagram) | Write-port muxes choosing between a store hit and a fill; completed diagram |
| [6](#cache-stage-6-direct-mapped-rtl-and-testbench) | `data_cache.sv`, `cache_top.sv` and `main_memory.sv` reset written; fixed writes hanging on `mem_ready` and the macOS Verilator build; testbench 17/17 pass |

## Cache Stage 1: Main memory for 1-word blocks

### What I implemented

I rewrote `main_memory.sv` so its port is one 32-bit word wide, to match a direct-mapped cache with 1-word blocks (the earlier version had a 128-bit port for 4-word blocks).

- `logic [31:0] ram [0:32767]` gives 128 KB.
- The word index is `mem_addr[16:2]`.
- Stores write only the enabled bytes:

```systemverilog
for (int i = 0; i < 4; i++)
    if (byte_en[i]) ram[idx][i*8 +: 8] <= mem_wdata[i*8 +: 8];
```

- `mem_req` / `mem_ready` handshake: memory pulses `mem_ready` for one cycle when the request is done.

### Errors and fixes

| Error | Cause | Fix |
|-------|-------|-----|
| Wrong branch taken on write | Dangling `else` attached to the inner `if` because of missing `begin`/`end` | Added `begin`/`end` around each branch |
| `mem_ready` stuck high | It was set but never cleared | Default `mem_ready <= 0` at the top of the `always_ff` block every cycle |

### Notes

The caller must hold `mem_req`, `mem_addr` and `mem_wdata` stable until `mem_ready`, so the cache FSM owns the handshake.

## Cache Stage 2: File structure and first diagram

### File structure

| File | Contents |
|------|----------|
| `data_cache.sv` | V / Tag / Data arrays, hit logic and the FSM in one module |
| `lsu.sv` | Load/store unit |
| `cache_top.sv` | Connects CPU side, LSU, cache and main memory |

No separate LRU module: a direct-mapped cache has only one place each address can go, so there is nothing to choose.

### Address split

```
 31                     8 7          2 1     0
+-------------------------+------------+-------+
|        Tag (24 b)       | Set (6 b)  | Byte  |
+-------------------------+------------+-------+
```

- 64 sets, so 6 set bits.
- 4 bytes per block, so 2 byte-offset bits. The arrays don't use `[1:0]`; only the LSU does, so I labelled it "for LSU".

### Diagram v1

- `Set[7:2]` goes into a 6-to-64 row decoder that selects one row of the V-flag (1 b), Tag (24 b) and Data (32 b) arrays.
- Hit = stored Tag equals `addr[31:8]` (24-bit comparator) AND V.
- FSM connects to main memory through `mem_req`, `mem_wr`, `mem_wdata`, `mem_byte_en`, `mem_addr` and `mem_ready`, and drives `stall` to the hazard unit.

## Cache Stage 3: LSU between CPU and cache

### What I changed

I first thought loads and stores needed separate blocks, then realised one LSU sits between the CPU and the cache and handles both. I redrew it next to the Data array, driving the write port.

![LSU diagram (direct-mapped and 2-way)](../../images/LSU/LSU_diagram_direct_2way.png)

- **Inputs:** `rs2_data`, `alu_result`, `funct3`, `rd_data` (from the Data array).
- **Store path:** makes the 4-bit `byte_en` mask (shifted left by the offset) and replicates `rs2_data` into the lanes to give `wr_data[31:0]`. Both go to the cache write port.
- **Load path:** shifts `rd_data` right by `addr[1:0] * 8` (offset 0, 1, 2, 3 gives shift 0, 8, 16, 24), then sign-extends (LB, LH) or zero-extends (LBU, LHU) to give `load_data` to the CPU.

| Instr | `byte_en` (offset 0 / 1 / 2 / 3) | `wr_data` |
|-------|----------------------------------|-----------|
| SB | `0001` / `0010` / `0100` / `1000` | `{4{rs2[7:0]}}` |
| SH | `0011` / – / `1100` / – | `{2{rs2[15:0]}}` |
| SW | `1111` | `rs2` |

### Why

The cache only ever stores and returns whole aligned words, and all the byte and halfword logic is in one place.

## Cache Stage 4: Write enable, fill and FSM

### Write enable

```
wr_en              = MemWrite (from control unit)
array write enable = (wr_en && hit) || fill
```

`mem_rdata` is 32 bits because b = 1 (it is only 128 bits with 4-word blocks).

### Error found: fill only wrote Data

My first diagram only wrote the Data array on a fill. Then V and Tag never change, so the same address misses again every time. Fixed: a fill writes the indexed row in one cycle with `V = 1`, `Tag = addr[31:8]` and `Data = mem_rdata`.

### FSM

Write-through, no-write-allocate, so no dirty bit is needed.

![Direct-mapped FSM](../../images/Cache/FSM_direct_mapping.png)

| From | Condition | To | Action |
|------|-----------|----|--------|
| IDLE | `rd_en && !hit` | READ_MISS | `mem_req = 1`, `mem_wr = 0` |
| READ_MISS | `mem_ready` | IDLE | `fill = 1` |
| IDLE | `wr_en` | WRITE | `mem_req = 1`, `mem_wr = 1` |
| WRITE | `mem_ready` | IDLE | store done in memory |

```
stall = (state != IDLE) || (rd_en && !hit) || wr_en;
```

The `(rd_en && !hit)` and `wr_en` terms make stall go high in the same cycle the miss or store is seen, before the FSM changes state. Every store stalls until `mem_ready` because it goes straight to memory.

### Address into the FSM

Added `address[31:0]` (= `alu_result`) as an FSM input so it can drive `mem_addr`. The FSM needs the full word address for main memory, not just the Set and Tag fields.

## Cache Stage 5: Write-port muxes and completed diagram

### What I implemented

Two things can write the arrays, a store hit and a fill, so the write port has two muxes selected by `fill`:

```
wdata   = fill ? mem_rdata : wr_data       // 32 b
byte_en = fill ? 4'b1111   : lsu_byte_en   // 4 b
```

A fill replaces the whole word. A store hit only changes the bytes the LSU enabled. I drew the write port as a separate detail to keep the main diagram readable.

The detail is in `data_cache/write_port_mux.pdf`.

### Completed diagram

![Direct-mapped cache, b = 1](../../images/Cache/direct_mapping_diagram.png)

### Still to add

The LSU `wr_data` and `byte_en` lines should also branch to the FSM, since they drive `mem_wdata` and `mem_byte_en` on a write-through.

## Cache Stage 6: Direct-mapped RTL and testbench

### What I implemented

I wrote the direct-mapped cache from the stage 5 diagram. Everything is in `rtl/Cache/directmap/`.

- `data_cache.sv`: V / Tag / Data arrays (64 rows), `hit = valid[set] && (tag[set] == addr_tag)`, and the write-through FSM with three states, IDLE / READ_MISS / WRITE.
- On a fill, V, Tag and Data are all written in the same cycle, and `rd_data` comes straight from `mem_rdata` so the load finishes that cycle.
- On a store hit only the enabled bytes change. Every store (hit or miss) goes to WRITE, since it's write-through.
- Stall:

```systemverilog
stall = ((state != IDLE) && !mem_ready) || (state == IDLE && ((rd_en && !hit) || wr_en));
```

- `cache_top.sv` now wires LSU → cache → main memory, so the CPU side only sees `alu_result`, `rs2data`, `funct3`, `rd_en`, `wr_en`, `load_data` and `stall`.

### Errors and fixes

| Error | Cause | Fix |
|-------|-------|-----|
| `mem_ready` was X at the start of simulation | `main_memory.sv` had no reset | Added `rst` and clear `mem_ready` on reset |
| Writes would hang forever | `mem_ready <= 1` was in the wrong place, so it was only set for reads | Moved it outside the read/write `if` so it's set for both (caught in review before running) |
| `'cstdint' file not found` on macOS | conda's Verilator uses its own hardcoded compiler, which can't see the macOS SDK headers | Reinstalled CommandLineTools with `softwareupdate`, then made the run script use `-MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++"` and set `SDKROOT` |

### Testbench

`tb/cache/dm_cache_tb.cpp` with `tb/cache/dm_cache_tb_top.sv` (cache + memory only, no LSU), run with `bash run_dm_cache_tb.sh`. It checks the data and the number of stall cycles for: idle, write miss (no allocate), read miss, read hit, write hit, conflict miss (same set, different tag), `sb` / `sh` byte writes, `sb` on a miss, reset, and 10,000 random loads/stores against a copy of memory in C++.

All 17 checks pass. The LSU testbench (`tb/lsu/tb_lsu.cpp`) and the `cache_top` testbench (`tb/cache/tb_cache_top.cpp`) pass too.

![Direct-mapped cache testbench passing](../../images/Cache/dm_cache_tb_pass.png)

### Still to do

Look at the waveforms to check `stall` timing and the `mem_req` / `mem_ready` handshake, then put the cache in the MEM stage.

## Next stages

- Check waveforms for `stall` timing and the `mem_req` / `mem_ready` handshake.
- Put the cache in the MEM stage and connect `stall` to the hazard unit.
- Run the reference program with the cache in place.
- 2-way set associative with one LRU bit per set, then 4-word blocks.
