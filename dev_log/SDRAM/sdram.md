# SDRAM controller and memory arbiter

This section covers the controller for the DE10-Lite's 64 MB SDRAM (IS42S16320, 16-bit data bus) and the arbiter that lets the D-cache, the I-cache and the page-table walker share it. There is no L2: the caches talk to the SDRAM through the arbiter.

| File | Description |
|---|---|
| `rtl/Memory/sdram_ctrl.sv` | SDRAM controller: power-up init, auto refresh, one 32-bit word per request (two 16-bit beats) |
| `rtl/Memory/mem_arbiter.sv` | Fixed-priority arbiter, D-cache > I-cache > walker, grant locked until `MemReady` |
| `tb/memory/sdram_model.sv` | SDRAM model that also checks the datasheet timing rules |
| `tb/memory/sdram_tb*`, `run_sdram_tb.sh` | Controller on its own, at 50 MHz and 100 MHz |
| `tb/memory/mem_arbiter_tb.cpp`, `mem_system_tb_top.sv`, `run_mem_arbiter_tb.sh` | Arbiter + controller, C++ plays the three masters |
| `tb/memory/two_cache_tb*`, `tw4_data_cache_copy.sv`, `run_two_cache_tb.sh` | Two real 2-way 4-word caches sharing the SDRAM |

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
bash tb/memory/run_sdram_tb.sh
bash tb/memory/run_mem_arbiter_tb.sh
bash tb/memory/run_two_cache_tb.sh
```

| Test | What it checks | Result |
|---|---|---|
| `run_sdram_tb.sh` | Init, refresh, reads and writes at 20 ns and 10 ns, 0 timing rule errors | Write 3 cycles, read 6 cycles at 50 MHz |
| `run_mem_arbiter_tb.sh` | Same-cycle order is D, I, P; grant lock; random traffic from 3 masters | 0 timing rule errors, 120 refreshes |
| `run_two_cache_tb.sh` | 512 instruction words loaded through the D-cache and fetched by the I-cache | 4000 fetches, 4512 D accesses, 0 timing rule errors |

The two-cache test also shows why `fence.i` must flush the I-cache: after a store to code, the I-cache still hits and returns the old instruction while the SDRAM has the new one.

![SDRAM, arbiter and two-cache tests: all passed](images/sdram_tests_pass.png)

---

## Still to do

- I-cache: real memory ports to the arbiter's I port
- `top.sv`: D-cache and I-cache through `mem_arbiter` into `sdram_ctrl`
- DE10-Lite pins, PLL with a phase-shifted SDRAM clock, timing constraints
