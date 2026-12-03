# SDRAM controller and memory arbiter

This section covers the controller for the DE10-Lite's 64 MB SDRAM (IS42S16320, 16-bit data bus) and the arbiter that lets the D-cache, the I-cache and the page-table walker share it. There is no L2: the caches talk to the SDRAM through the arbiter.

| File | Description |
|---|---|
| `rtl/Memory/sdram_ctrl.sv` | SDRAM controller: power-up init, auto refresh, one 32-bit word per request (two 16-bit beats) |
| `rtl/Memory/mem_arbiter.sv` | Fixed-priority arbiter, D-cache > I-cache > walker, grant locked until `MemReady` |
| `tests/tb/memory/sdram_model.sv` | SDRAM model that also checks the datasheet timing rules |
| `tests/tb/memory/sdram_tb*`, `run_sdram_tb.sh` | Controller on its own, at 50 MHz and 100 MHz |
| `tests/tb/memory/mem_arbiter_tb.cpp`, `mem_system_tb_top.sv`, `run_mem_arbiter_tb.sh` | Arbiter + controller, C++ plays the three masters |
| `tests/tb/memory/two_cache_tb*`, `tw4_data_cache_copy.sv`, `run_two_cache_tb.sh` | Two real 2-way 4-word caches sharing the SDRAM |

---

## Handshake

Both modules use the same handshake as `tw4_main_memory`, so the caches did not need to change:

- the master raises `MemReq` and holds `MemAddr`, `MemWData` and `MemByteEn` steady
- the memory side pulses `MemReady` high for exactly one cycle when the access is done
- on a read, `MemRData` is valid in that cycle

## SDRAM controller

Every access is `ACTIVE` -> `READ`/`WRITE` with auto precharge, burst length 2, low half first. Refresh runs every 7.4 µs (the limit is 7.8 µs). Timing parameters are in clock cycles and default to 50 MHz (20 ns).

Address map (byte address, 26 bits = 64 MB):

| Bits | Use |
|---|---|
| `Addr[25:24]` | bank |
| `Addr[23:11]` | row |
| `Addr[10:2]` | column (word) |

`DQ` is split into `DqOut` / `DqOe` / `DqIn` so Verilator can simulate it. On the FPGA: `assign DRAM_DQ = DqOe ? DqOut : 16'bz;` and `assign DqIn = DRAM_DQ;`.

## Arbiter

Priority is D-cache, then I-cache, then walker. Once a master wins, the grant is locked until its `MemReady`, so a higher-priority master can't change the address in the middle of an access. `MemReady` only goes back to the owner.

---

## Testing

```bash
conda deactivate
bash tests/tb/memory/run_sdram_tb.sh
bash tests/tb/memory/run_mem_arbiter_tb.sh
bash tests/tb/memory/run_two_cache_tb.sh
```

| Test | What it checks | Result |
|---|---|---|
| `run_sdram_tb.sh` | Init, refresh, reads and writes at 20 ns and 10 ns, 0 timing rule errors | Write 3 cycles, read 6 cycles at 50 MHz |
| `run_mem_arbiter_tb.sh` | Same-cycle order is D, I, P; grant lock; random traffic from 3 masters | 0 timing rule errors, 120 refreshes |
| `run_two_cache_tb.sh` | 512 instruction words loaded through the D-cache and fetched by the I-cache | 4000 fetches, 4512 D accesses, 0 timing rule errors |

The two-cache test also shows why `fence.i` must flush the I-cache: after a store to code, the I-cache still hits and returns the old instruction while the SDRAM has the new one.

![SDRAM, arbiter and two-cache tests: all passed](images/sdram_tests_pass.png)

---

## Wiring the caches through the arbiter

The D-cache and the I-cache now share one memory through `mem_arbiter`. In simulation the memory behind the arbiter is still `tw4_main_memory`; on the board it becomes `sdram_ctrl`.

| File | Change |
|---|---|
| `rtl/Cache/twoway4/tw4_cache_top.sv` | `tw4_main_memory` moved out, the D-cache's `Mem*` port goes out to the arbiter's D port |
| `rtl/Cache/icache/icache.sv` | Real `MemReq` / `MemAddr` / `MemReady` / `MemRData` port to the arbiter's I port, no more combinational `IAddr` / `IData` |
| `rtl/top.sv` | `mem_arbiter` + `tw4_main_memory` in `g_cache`; with `DATA_CACHE = 0` the I-cache reads `data_mem` one cycle per word |
| `tests/run_top_tb.sh`, `tests/boot/run_boot_tb.sh` | Add `rtl/Memory/mem_arbiter.sv` |

### I-cache fill address

Before, the I-cache got its word in the same cycle it asked, so the PC could never change during a fill. Now a fill takes several cycles, and the hazard unit lets the PC move on a branch redirect even during an I-cache miss. The word then came back for the old PC but was stored under the new one, and the boot test with `DATA_CACHE = 1` failed.

The fix keeps the miss address while a fill is in flight:

- `busy` goes high when `MemReq` starts and low on `MemReady`; `miss_pc` holds the PC the fill is for
- the cache looks at `miss_pc` while `busy`, and at `PC` otherwise
- `Miss` stays high if `PC != miss_pc`, so the returned word is never handed to the wrong PC
- `FlushDone` waits for `!busy`, so `fence.i` never resets the cache in the middle of a fill

### Result

```bash
bash tests/run_top_tb.sh && bash tests/boot/run_boot_tb.sh
```

All 30 programs pass with and without the D-cache, and the boot test passes with `DATA_CACHE = 0` (5704 cycles) and `DATA_CACHE = 1` (8511 cycles).

![run_top_tb.sh with the arbiter: all 30 runs passed](images/top_tb_arbiter_pass.png)

![run_boot_tb.sh with the arbiter: both versions pass](images/boot_tb_arbiter_pass.png)

---

## Running the CPU on the SDRAM

`top.sv` has a new parameter `USE_SDRAM`. With `USE_SDRAM = 1` the memory behind the arbiter is `sdram_ctrl` and the `DRAM_*` ports drive the SDRAM; with `USE_SDRAM = 0` (the default) it is still `tw4_main_memory` and the `DRAM_*` pins sit idle, so the other tests don't change.

| File | Description |
|---|---|
| `rtl/top.sv` | `USE_SDRAM` parameter, `DRAM_*` ports, `sdram_ctrl` or `tw4_main_memory` behind the arbiter |
| `tests/tb/sdram/top_sdram.sv` | `top` with `USE_SDRAM = 1` wired to `sdram_model` |
| `tests/tb/sdram/run_top_sdram_tb.sh` | Runs the `run_top_tb.sh` programs on it, reusing `top_tb.cpp` |

```bash
bash tests/tb/sdram/run_top_sdram_tb.sh
```

14 programs pass with 0 SDRAM timing errors. `pdf` is left out because its samples are preloaded into `tw4_main_memory`, and the SDRAM starts empty. Programs that touch memory take about 10,000 cycles longer, because the SDRAM's power-up init has to finish first.

![run_top_sdram_tb.sh: 14 passed, 0 failed](images/top_sdram_tb_pass.png)
