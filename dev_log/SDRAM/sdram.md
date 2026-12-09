# SDRAM Controller and Memory Arbiter Development Log (Bertha)

A controller for the DE10-Lite's 64 MB SDRAM and an arbiter so the D-cache, I-cache and page-table walker can share it. There's no L2: the caches go straight to the SDRAM through the arbiter.

| Stage | Summary |
|-------|---------|
| [1](#stage-1-sdram-controller) | `sdram_ctrl.sv`: init, refresh, one 32-bit word per request as two 16-bit beats |
| [2](#stage-2-arbiter) | `mem_arbiter.sv`: fixed priority D > I > walker, grant locked until `MemReady` |
| [3](#stage-3-testing-the-memory-system) | Controller, arbiter and two caches tested against an SDRAM model that checks timing |
| [4](#stage-4-wiring-the-caches-through-the-arbiter) | Both caches go through the arbiter; fixed the I-cache storing a word under the wrong PC |
| [5](#stage-5-running-the-cpu-on-the-sdram) | `USE_SDRAM` in `top.sv`; CPU programs pass on the SDRAM model |

Both modules use the same handshake as `tw4_main_memory`, so the caches didn't change: the master holds `MemReq` and its address / data steady, and memory pulses `MemReady` for one cycle when done.

## Block diagram

![Memory system block diagram](images/memory_system_block_diagram.png)

The memory system: `mem_arbiter` picks between the D-cache, I-cache and page-table walker (D > I > PTW) and passes the request to `sdram_ctrl`, whose init and access state machines drive the 64 MB SDRAM. `tw4_main_memory` (`USE_SDRAM = 0`) is the simulation-only alternative.

## Stage 1: SDRAM controller

Every access is `ACTIVE` → `READ` / `WRITE` with auto precharge, 2 beats of 16 bits. Refresh runs every 7.4 µs (limit 7.8 µs). The address splits into bank `[25:24]`, row `[23:11]` and column `[10:2]`.

Verilator can't simulate a tristate pin, so `DQ` is split into `DqOut` / `DqOe` / `DqIn`. On the FPGA: `assign DRAM_DQ = DqOe ? DqOut : 16'bz;` and `assign DqIn = DRAM_DQ;`.

## Stage 2: Arbiter

Priority is D-cache, then I-cache, then walker. Once a master wins, the grant is locked until its `MemReady`, so a higher-priority request can't change the address mid-access.

## Stage 3: Testing the memory system

`tests/tb/memory/sdram_model.sv` models the SDRAM and checks the datasheet timing rules.

```bash
conda deactivate
bash tests/tb/memory/run_sdram_tb.sh
bash tests/tb/memory/run_mem_arbiter_tb.sh
bash tests/tb/memory/run_two_cache_tb.sh
```

![SDRAM, arbiter and two-cache tests: all passed](images/sdram_tests_pass.png)

**Test summary:**

- **SDRAM controller:** power-up init; a write takes 3 cycles and a read 6 at 50 MHz; byte and halfword writes; the edges of the 64 MB address range; 3000 random accesses; refresh keeps running while idle. Run at 50 MHz and 100 MHz.
- **Arbiter:** when all three ask at once the order is D, I, walker; a request in progress can't be interrupted; 6000 random requests return the right data.
- **Two caches:** the D-cache writes a program and the I-cache fetches it at the same time. After a store to code, the I-cache still has the old instruction, which is why `fence.i` must flush it.
- All three: 0 SDRAM timing-rule errors.

## Stage 4: Wiring the caches through the arbiter

`tw4_main_memory` moved out of `tw4_cache_top`, and the D-cache and I-cache now reach memory through `mem_arbiter` in `top.sv`. In simulation the memory behind it is `tw4_main_memory`; on the board it's `sdram_ctrl`.

**Error: the I-cache stored a word under the wrong PC.** A fill now takes several cycles, and a branch can move the PC during an I-cache miss. The word came back for the old PC but was stored under the new one, so the boot test with the data cache failed. Fixed by remembering the miss address (`miss_pc`) while a fill is in flight:

- The cache looks at `miss_pc` while busy, and `Miss` stays high if `PC != miss_pc`.
- `FlushDone` waits until the fill is done, so `fence.i` never resets the cache mid-fill.

```bash
bash tests/run_top_tb.sh && bash tests/boot/run_boot_tb.sh
```

![run_top_tb.sh with the arbiter: all 30 runs passed](images/top_tb_arbiter_pass.png)

**Test summary:**

- Every CPU program runs with and without the data cache, now with both caches sharing memory through the arbiter, and passes only if `a0` ends with the expected value.

![run_boot_tb.sh with the arbiter: both versions pass](images/boot_tb_arbiter_pass.png)

**Test summary:**

- The boot ROM boots the fake OpenSBI and kernel to `a0 = 0xB007`, with and without the data cache. The cache version failed before the fix above.

## Stage 5: Running the CPU on the SDRAM

`top.sv` has a new parameter `USE_SDRAM`. With `1`, `sdram_ctrl` sits behind the arbiter and drives the `DRAM_*` pins; with `0` (default) nothing else changes.

```bash
bash tests/tb/sdram/run_top_sdram_tb.sh
```

![run_top_sdram_tb.sh: 14 passed, 0 failed](images/top_sdram_tb_pass.png)

**Test summary:**

- The CPU programs run with the real SDRAM controller and the SDRAM model as main memory, with 0 timing-rule errors.
- `pdf` is left out, because its samples are preloaded into `tw4_main_memory` and the SDRAM starts empty.
