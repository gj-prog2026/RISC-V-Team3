# I-Cache Development Log (Bertha)

A read-only i-cache between fetch and memory. I reused my direct-mapped `data_cache` unchanged, so `icache.sv` is just a small wrapper around it.

| Stage | Summary |
|-------|---------|
| [1](#stage-1-reusing-the-direct-mapped-cache) | Wrapped `data_cache`: 64 lines of 1 word, writes tied off |
| [2](#stage-2-boot-rom-and-fencei) | Boot ROM not cached; `fence.i` flush reuses the cache reset |
| [3](#stage-3-pc-moving-during-a-fill) | Fixed a fill being stored under the wrong PC |
| [4](#stage-4-testing) | Testbench with a memory model; 19/19 pass |

## Stage 1: Reusing the direct-mapped cache

Fetch only reads, so the direct-mapped cache already does what an i-cache needs. Same split as before: tag `[31:8]`, set `[7:2]`, offset `[1:0]`.

- `Addr` = `PC`, `ReadData` = `Instr`, `Stall` = `Miss`
- `MemWrite`, `WriteData` and `ByteEn` tied to 0 (read-only)
- The memory side goes to the arbiter's I port, with the same handshake as the D-cache

A hit returns the instruction in the same cycle. A miss holds `Miss` high until memory answers.

## Stage 2: Boot ROM and `fence.i`

- **Boot ROM.** It's read straight from `instr_mem`, so a PC in `0xBFC00xxx` skips the cache (`cacheable = PC[31:12] != 20'hBFC00`).
- **Flush.** `fence.i` sets `Flush`, which goes into the cache's reset. Reset already clears every valid bit, so I didn't need new logic. `FlushDone` goes high the next cycle, and there are no fills while `Flush` is high.

How the pipeline waits for `FlushDone` is in the [Zifencei log](../Fencei/Fencei.md).

## Stage 3: PC moving during a fill

**Error: a fill was stored under the wrong PC.** With the arbiter and SDRAM, a fill takes several cycles, and a taken branch can move the PC in the middle. The word came back for the old PC but was written to the new PC's line, so the boot test with the data cache failed.

Fixed by remembering the miss address while a fill is running:

```systemverilog
assign CAddr     = busy ? miss_pc : PC;
assign Miss      = CStall || (busy && (PC != miss_pc));
assign FlushDone = Flush && flushed && !busy;
```

- The cache uses `miss_pc` until the fill is done, so the word goes to the right line.
- If the PC has moved, `Miss` stays high and the new PC misses on its own after.
- `FlushDone` waits for the fill, so `fence.i` never resets the cache halfway through one.

## Stage 4: Testing

I tested `icache.sv` on its own. A small C++ memory model plays the arbiter: it takes a request, waits 4 cycles, then returns a known word for that address.

```bash
bash tests/tb/icache/run_icache_tb.sh
```


**Test summary:**

- A miss stalls and returns the right word; the next fetch hits with no request.
- 64 words take exactly 64 requests, then all 64 hit.
- A new tag on the same line misses and evicts the old one.
- A boot ROM PC gives no miss and no request.
- If the PC moves during a fill, the old fill still lands on its line, then the new PC fills.
- `FlushDone` comes the cycle after `Flush`, lines miss again afterwards, and a flush during a fill waits for it.
