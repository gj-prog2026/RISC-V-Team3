# I-Cache Development Log (Bertha)

A read-only i-cache between fetch and memory. It started as a small wrapper around my direct-mapped `data_cache` (stages 1 to 4). In stage 5 it got its own line store with 4-word lines, filled by one SDRAM burst.

| Stage | Summary |
|-------|---------|
| [1](#stage-1-reusing-the-direct-mapped-cache) | Wrapped `data_cache`: 64 lines of 1 word, writes tied off |
| [2](#stage-2-boot-rom-and-fencei) | Boot ROM not cached; `fence.i` flush reuses the cache reset |
| [3](#stage-3-pc-moving-during-a-fill) | Fixed a fill being stored under the wrong PC |
| [4](#stage-4-testing) | Testbench with a memory model; 19/19 pass |
| [5](#stage-5-4-word-lines-with-burst-fills) | 4-word lines in a new `icache_lines.sv`, one burst per miss; 14/14 pass |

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

## Stage 5: 4-word lines with burst fills

**Problem: Linux on Board B was very slow.** With 1-word lines every new instruction address was a miss, and each miss cost a full SDRAM access. That came to about 10 cycles per instruction. With 16-byte lines, one SDRAM burst brings in 4 instructions, and the next 3 fetches hit.

**New line store, `icache_lines.sv`.** `data_cache.sv` is shared with the D-cache tests, so I left it alone and gave the i-cache its own storage:

- `NLINES` lines × 4 words (default 16, so still 256 bytes). It's a parameter, so 32 or 64 lines is a one-number change.
- Tag `[31:8]`, index `[7:4]`, word `[3:2]`.
- When a fill starts, the line's valid bit is cleared and its new tag is written. Valid is set only when the last word is in, so a line is never valid with words missing.

**New ports.** These follow the interface agreed with the arbiter and `sdram_ctrl`:

| Port | Meaning |
|------|---------|
| `MemAddr` | line address `{miss_pc[31:4], 4'b0}`, held until `MemReady` |
| `MemBurst` | 1 whenever `MemReq` is 1 (every i-cache request is a line read) |
| `MemRValid` | one pulse per word, `+0, +4, +8, +12`; `MemReady` comes with the 4th |

**Fill.** A 2-bit `beat` counter picks the word that each `MemRValid` writes. The instruction is delivered when `MemReady` arrives, as before. If the missed word is the last one, it comes straight from `MemRData`. While a fill is running, every fetch misses, including fetches from the same line.

**`fence.i` rule kept.** The 7 Dec deadlock fix (a flush must not reset the cache in the middle of a fill) now drives the fill logic and the line store through one reset:

```systemverilog
assign crst = rst || (Flush && !MemReq);   // never drop MemReq mid-fill
assign FlushDone = Flush && flushed && !busy;
```

A line that is filling when a flush arrives does not end up valid. `Flush` is still high when the fill ends, so the cache is cleared straight after.

**Testing.** The memory model now answers with 4-beat bursts, with gaps between beats if wanted. Every cycle it checks `MemBurst` = 1, a 16-byte aligned address, and that `MemReq` and `MemAddr` are held. With the flush gating removed, `FlushDuringFillDoesNotAbandonRequest` fails, so the deadlock test still catches the bug.

```bash
bash tests/tb/icache/run_icache_tb.sh
```

![icache burst tb pass](images/icache_burst_tb_pass.png)

**Test summary:**

- A cold miss makes one burst request; 8 sequential fetches make 2 requests.
- After one fill, all 4 words hit in 1 cycle with the right data.
- A miss on word 1, 2 or 3 requests the line-aligned address and returns the right word.
- Gaps of 0 to 5 cycles between beats still give correct data, and so does any latency from 1 to 12.
- A fetch from the same line during the fill waits; it never hits on a half-filled line.
- A flush at every cycle offset across the fill finishes without dropping the request, and the line misses again after it. 14/14 pass.
