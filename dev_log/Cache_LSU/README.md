# Cache and LSU Development Log (Bertha)

[← Back to cache README](../../Cache_LSU/README.md)

Data cache (direct-mapped, then 2-way) and LSU. This log is about how the design got to where it is: what I decided, what I got wrong, and how I fixed it. For the final design, ports and how to run the tests, see the [cache README](../../Cache_LSU/README.md).

| Stage | Summary |
|-------|---------|
| [1](#stage-1-main-memory-for-1-word-blocks) | Shrank `main_memory.sv` to a 32-bit port; fixed a dangling `else` and `mem_ready` stuck high |
| [2](#stage-2-file-structure-and-first-diagram) | Decided the file split and drew the first diagram |
| [3](#stage-3-one-lsu-instead-of-separate-load-and-store-blocks) | Merged loads and stores into one LSU |
| [4](#stage-4-fill-and-fsm) | Found that fill only wrote Data; designed the write-through FSM and stall |
| [5](#stage-5-write-port-muxes) | Write-port muxes for store hit vs fill; completed diagram |
| [6](#stage-6-writing-the-rtl-and-testing) | Wrote the RTL; fixed `mem_ready` reset, a write hang and the macOS build; 17/17 tests pass |
| [7](#stage-7-lsu-testbench) | Tested the LSU on its own; fixed folder names with spaces, relative paths, a missing newline and a garbled paste; 120/120 pass (520/520 in the latest run) |
| [8](#stage-8-lsu--cache--memory-together) | Tested everything together through `cache_top`; fixed a file name mismatch and another missing newline; made the run scripts work on Linux too; 15/15 pass |
| [9](#stage-9-2-way-set-associative-b--1) | 2-way cache with one LRU bit per set; cleaned up leftover direct-mapped names and file/module name mismatches; moved to the team repo; both tests pass |
| [10](#stage-10-2-way-with-4-word-blocks) | 2-way with 4-word blocks: word-by-word refill with a counter; fixed module names, script paths, a misnamed wrapper and the Mac `ar` error; both tests pass |

![Simple overview](../../images/Cache_LSU/simple_overview.png)

## Stage 1: Main memory for 1-word blocks

The `main_memory.sv` I had was from the 2-way prototype, with a 128-bit port for 4-word blocks. For a direct-mapped cache with 1-word blocks that's more than needed, so I cut it down to one 32-bit word per access and added `byte_en` so stores only write the bytes they need.

**Errors**

- **Wrong branch taken on writes.** I left out `begin`/`end`, so the `else` attached to the inner `if` (dangling `else`). Fixed by adding `begin`/`end` around each branch.
- **`mem_ready` stuck high.** I set it but never cleared it. Fixed by defaulting `mem_ready <= 0` at the top of the `always_ff` every cycle, so it only pulses for one cycle.

I also decided the cache FSM owns the handshake: it has to hold `mem_req`, `mem_addr` and `mem_wdata` steady until `mem_ready`.

## Stage 2: File structure and first diagram

I split the design into `data_cache.sv` (arrays, hit logic, FSM), `lsu.sv` and `cache_top.sv`. I thought about a separate LRU module, but direct-mapped has only one place each address can go, so there's nothing to choose and it isn't needed.

For the first diagram I worked out the address split (64 sets → 6 set bits, 4 bytes per word → 2 offset bits, the rest is tag). The arrays never use `addr[1:0]`, only the LSU does, so I labelled it "for LSU" on the diagram.

## Stage 3: One LSU instead of separate load and store blocks

At first I drew separate blocks for loads and stores. Then I realised one LSU sitting between the CPU and the cache can do both: on the way in it builds `byte_en` and lines up the store data, and on the way out it shifts and extends the loaded word. That way the cache only deals with whole aligned words, and all the byte/halfword logic is in one place.

![LSU diagram](../../images/Cache_LSU/lsu_diagram_direct_2way.png)

## Stage 4: Fill and FSM

**Error: fill only wrote Data.** My first diagram only wrote the Data array on a read miss. But then V and Tag never change, so the same address misses forever. Fixed: a fill writes V = 1, Tag and Data together in one cycle.

I chose write-through, no-write-allocate, because then there's no dirty bit and no write-back on eviction, which keeps the FSM to three states (IDLE / READ_MISS / WRITE).

![Direct-mapped FSM](../../images/Cache_LSU/dm_cache/fsm_direct_mapping.png)

For stall, my first version was:

```
stall = (state != IDLE) || (rd_en && !hit) || wr_en;
```

The extra terms are there so stall goes high in the same cycle the miss or store is seen, before the FSM has changed state. (This changed again in stage 6.)

I also realised the FSM needs the full `address[31:0]` (= `alu_result`) to drive `mem_addr`, not just the Set and Tag, so I added it as an input on the diagram.

## Stage 5: Write-port muxes

Two things can write the arrays, a store hit and a fill, so the write port needs a mux on the data and on `byte_en`, both selected by `fill`. A fill always writes all 4 bytes; a store hit uses the LSU's `byte_en`. I drew this as a separate detail (`write_port_mux.pdf`) so the main diagram stays readable.

![Direct-mapped cache, b = 1](../../images/Cache_LSU/dm_cache/direct_mapping_diagram.png)

One thing missing from the diagram at this point: the LSU's `wr_data` and `byte_en` also need to go to the FSM, because on a write-through they become `mem_wdata` and `mem_byte_en`.

## Stage 6: Writing the RTL and testing

I wrote `data_cache.sv`, `cache_top.sv` and `lsu.sv` from the diagrams (all in `rtl/Cache/directmap/`). `cache_top` now wires LSU → cache → memory, so the CPU side only sees `alu_result`, `rs2data`, `funct3`, `rd_en`, `wr_en`, `load_data` and `stall`.

Two changes from the diagram while writing it:

- On a fill, `rd_data` comes straight from `mem_rdata`, so the load finishes in the fill cycle instead of needing one more.
- Stall became `((state != IDLE) && !mem_ready) || (state == IDLE && ((rd_en && !hit) || wr_en))`. The stage 4 version kept stall high for one cycle too long, because `state != IDLE` is still true in the cycle `mem_ready` arrives.

**Errors**

- **`mem_ready` was X at the start of simulation.** `main_memory.sv` had no reset. Added `rst` and clear `mem_ready` on reset.
- **Writes would hang forever.** `mem_ready <= 1` was inside the read branch, so it was never set for writes and the FSM would wait in WRITE forever. Caught in review before running; moved it so it's set for both.
- **`'cstdint' file not found` on macOS.** conda's Verilator uses its own hardcoded compiler, which can't see the macOS SDK headers. Reinstalled CommandLineTools with `softwareupdate`, then made the run script use the system clang (`-MAKEFLAGS "CXX=/usr/bin/clang++ LINK=/usr/bin/clang++"`) and set `SDKROOT`.

**Testing.** I tested the cache and memory on their own first (no LSU), checking both the data and how many cycles it stalls, so a wrong stall shows up even when the data is right. All 17 checks pass.

![Testbench passing](../../images/Cache_LSU/dm_cache/dm_cache_tb_pass.png)

## Stage 7: LSU testbench

Before putting the LSU and cache together, I tested the LSU on its own (`tb/Cache_LSU/lsu_tb.cpp`, run with `bash run_lsu_tb.sh`). It's combinational, so the testbench sets `alu_result`, `rs2data`, `funct3` and `rd_data` and checks `byte_en`, `wr_data` and `load_data` for the different load and store types. That way if something breaks later in `cache_top`, I know it's not the byte shifting or sign extension.

Build problems:

- **`make` can't handle spaces in folder names.** My folders were called things like `Cache and LSU`, and the Verilator-generated makefile split the paths at the spaces. Renamed them all to `Cache_LSU` (`images/`, `tb/` and `dev log/`).
- **Relative paths failed.** `make` runs inside `obj_dir`, so paths like `rtl/...` didn't point anywhere from there. Fixed by using `$PWD/` in front of every path in the run script.
- **Verilator `-Wall` error on `lsu.sv`.** The file had no newline at the end, which `-Wall` flags (EOFNEWLINE). Added the newline.
- **Garbled testbench.** I first made `lsu_tb.cpp` by pasting a heredoc into the terminal, and the paste messed up the file. Recreated it in VS Code instead.

Directed tests: 0 fails, 120/120 passed. (The latest run is 520/520.)

![LSU testbench passing](../../images/Cache_LSU/lsu_tb_pass.png)

## Stage 8: LSU + cache + memory together

With the cache and the LSU each passing on their own, I tested them together through `cache_top` (`tb/Cache_LSU/directmap/cache_top_tb.cpp`, run with `bash run_cache_top_tb.sh`). This time the testbench drives the CPU-side signals (`alu_result`, `rs2data`, `funct3`, `rd_en`, `wr_en`) and checks `load_data`, so it covers the whole path from a store, through the cache and memory, back out of a load.

15 directed tests:

- `sw` then `lw` to the same address: miss first, then hit.
- `sb` into each byte of a word, then read it back with `lw`, `lb` and `lbu` to check sign vs zero extension.
- `sh` into both halves, then `lw`, `lh` and `lhu`.
- `sb` to a word that's already in the cache, to check a store hit only changes one byte.
- `0x400` and `0x500` map to the same set, so loading one evicts the other (conflict miss).

**Errors**

- **Script couldn't find the testbench.** I'd named the file `cache_top_tb.cpp` but the run script was looking for `tb_cache_top.cpp`. Made the names match.
- **Another missing newline.** Same `-Wall` EOFNEWLINE error as in stage 7, this time on a different `.sv` file.

I also wrapped the macOS compiler fix in the run scripts in `if [[ "$(uname)" == "Darwin" ]]`, so teammates on Linux can run the same scripts without it breaking their build.

All 15 pass.

![cache_top testbench passing](../../images/Cache_LSU/dm_cache/cache_top_tb_pass.png)

## Stage 9: 2-way set associative (b = 1)

Next I made the cache 2-way to cut conflict misses. To keep the comparison with direct-mapped fair I kept the same total size, 64 words: 32 sets × 2 ways. With one fewer set bit, the tag grows by one bit to `[31:7]` (25 b) and the set is `[6:2]` (5 b).

![2-way block diagram](../../images/Cache_LSU/tw_cache/two_way_diagram.png)

What changed and what didn't:

- **Same:** the LSU, main memory and the FSM (IDLE / READ_MISS / WRITE). `tw_cache_top` only swaps module names.
- **Two of everything in the cache:** two V / Tag / Data arrays, two comparators giving `hit0` and `hit1`, `hit = hit0 | hit1`, and a mux on `rd_data` picked by `hit_way = hit1`.
- **One LRU bit per set**, pointing at the way to replace next, so `victim = lru_q[set]`.

![LRU diagram](../../images/Cache_LSU/lru_diagram_2ways.png)

The LRU bit only changes on a hit or when a fill finishes (`lru_we = hit | fill_done`). After a fill the other way becomes LRU (`~victim`); after a hit, the way that wasn't used becomes LRU (`~hit_way`). A fill writes into the victim way and a store hit writes into the hit way. I gated the store hit with `state == IDLE` so a store doesn't write the array twice (once when it's seen, again while waiting in WRITE).

I put everything in `rtl/Cache/twoway/` and gave every file and module a `tw_` prefix (`tw_data_cache`, `tw_main_memory`, `tw_lsu`, `tw_cache_top`) so they don't clash with the direct-mapped ones.

**Errors**

- **Leftovers from the direct-mapped version.** I copied `data_cache.sv` and missed some old names: `valid` / `tag` / `data` instead of the per-way arrays, a reset loop still going to 64, `addr_tag` still 24 bits and assigned twice, `rd` instead of `rd_en`, and `rd_data` not going through the way mux. Fixed each one.
- **File name vs module name.** Verilator expects them to match. `tw_main_memory.sv` still declared `main_memory`, and the testbench wrapper still instantiated `main_memory`. Renamed both.
**Testing.** Same order as direct-mapped: cache + memory first, then everything through `tw_cache_top`. The tests in `tb/Cache_LSU/twoway/` focus on what's new in 2-way:

- two tags in the same set both staying cached (which would evict each other in direct-mapped),
- LRU eviction picking the right way, and a store hit counting as a use,
- store hits in one way not touching the other way,
- a random test against a reference model of a 2-way LRU cache, checking both the data and whether each access hit or missed.

The `tw_cache_top` test then runs every load/store type on both ways of one set, and a random test against a byte model.

Moving the files into the team repo broke the build at first:

- **Run-script paths.** I moved the direct-mapped testbenches into `tb/Cache_LSU/directmap/` and the 2-way ones into `tb/Cache_LSU/twoway/`, so the paths in the run scripts were wrong. Updated every script.
- **Stale `obj_dir`.** Even with the scripts fixed, the build still looked for the old `tb/cache/` path, because the generated makefiles in `obj_dir` still had it. Fixed with `rm -rf obj_dir` and a clean rebuild.

Both pass on my Mac: the cache test with 0 failed (0 data and 0 hit/miss mismatches in the random test), and `tw_cache_top` with all tests passed.

![2-way cache testbench passing](../../images/Cache_LSU/tw_cache/tw_cache_tb_pass.png)

![2-way cache_top testbench passing](../../images/Cache_LSU/tw_cache/tw_cache_top_tb_pass.png)

## Stage 10: 2-way with 4-word blocks

The last version uses 4-word blocks for spatial locality. Still 64 words in total, so 8 sets × 2 ways × 4 words. The address becomes tag `[31:7]`, set `[6:4]`, word `[3:2]`.

![2-way, 4-word block diagram](../../images/Cache_LSU/tw4_cache/two_way_four_block_diagram.png)

I kept main memory's 32-bit port instead of going back to the old 128-bit one, so a miss has to fetch the block one word at a time. A counter `cnt` goes 0 to 3 and builds the address:

```
mem_addr = {addr[31:4], cnt, 2'b00}
```

V, Tag and the LRU bit are only set on the 4th word (`fill_done`), and `stall` stays high until then, so the CPU never sees half a block. A read miss now stalls 9 cycles instead of 2. The LRU logic is the same as for b = 1.

![2-way, 4-word FSM](../../images/Cache_LSU/tw4_cache/fsm_twoway4.png)

The RTL is in `rtl/Cache/twoway4/` with a `tw4_` prefix on every file and module.

**Errors**

- **Module names not renamed.** Some modules still had their old names instead of `tw4_`, so they didn't match the file names. Renamed them.
- **Wrong script paths.** The run scripts still pointed at the old folders. Fixed them to use `rtl/Cache/twoway4/` and `tb/Cache_LSU/twoway4/`.
- **Wrapper saved under the wrong name.** `tw4_cache_tb_top.sv` was saved with a different file name, so the build couldn't find it. Renamed it.
- **`Vtw4_cache_top__ALL.a` not found on Mac.** The LSU + cache build was picking up conda's `arm64-apple-darwin` `ar` / `ranlib`. Fixed with `conda deactivate` (or `AR` / `RANLIB` set to `/usr/bin/` in the `MAKEFLAGS`).

**Testing.** Same two steps again (`tb/Cache_LSU/twoway4/`). The cache-only test is about what's new with 4-word blocks: one miss brings in the whole block so the other 3 words hit, two tags in one set, LRU eviction (and a hit changing which way gets evicted), store hits only changing their own word, and store misses not allocating. 0 failed.

![2-way 4-word cache testbench passing](../../images/Cache_LSU/tw4_cache/tw4_cache_tb_pass.png)

The `tw4_cache_top` test checks loads and stores across a block, a byte load that misses in the middle of a block, `sb` / `sh` into cached words, sub-word stores in both ways of one set, and a random test against a byte model. All tests passed.

![2-way 4-word cache_top testbench passing](../../images/Cache_LSU/tw4_cache/tw4_cache_top_tb_pass.png)

## Next

- Compare hit rates of the three designs.
- Check waveforms for `stall` timing and the `mem_req` / `mem_ready` handshake.
- Put the cache in the MEM stage and connect `stall` to the hazard unit.
- Run the reference program with the cache in place.
