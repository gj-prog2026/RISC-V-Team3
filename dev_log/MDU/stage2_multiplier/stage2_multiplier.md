# Stage 2: Multiplier (RV32M `mul`, `mulh`, `mulhsu`, `mulhu`)

[← Previous: stage 1, divider](../stage1_divider/stage1_divider.md)

The multiplier is the second half of our MDU. Unlike the [divider](../stage1_divider/stage1_divider.md), which works on one operation for many cycles, the multiplier is **pipelined**: it accepts a new operation every cycle and each result comes out 2 cycles later. This page explains what it computes, how one signed multiplier covers all four instructions, and how the pipeline handles stalls and flushes.

| Section | Summary |
|---|---|
| [1](#1-what-the-unit-does) | The four multiply instructions |
| [2](#2-one-multiplier-for-all-four-ops) | Widening to 33 bits so one signed multiply covers every signedness |
| [3](#3-interface) | `mul_top` ports and the valid/ready handshake |
| [4](#4-pipeline-overview) | Two pipeline registers and where the multiply sits |
| [5](#5-block-by-block) | Each module and the design decisions behind it |
| [6](#6-stalls-flushes-and-timing) | `advance`, back-pressure, flush, latency and throughput |
| [7](#7-shared-decode-and-parameters) | Changes to `mdu_decode` and `mdu_pkg` |
| [8](#8-file-map) | Where everything is |
| [9](#9-verification) | Testbench and results |

---

## 1. What the unit does

A 32 × 32 multiply gives a 64-bit product. RISC-V splits it into two instructions: one returns the low 32 bits, the others return the high 32 bits with the operands read as signed or unsigned.

| Instruction | `funct3` | `a` | `b` | Result |
|---|---|---|---|---|
| `mul`    | `000` | either | either | low 32 bits of `a × b` |
| `mulh`   | `001` | signed   | signed   | high 32 bits |
| `mulhsu` | `010` | signed   | unsigned | high 32 bits |
| `mulhu`  | `011` | unsigned | unsigned | high 32 bits |

**Why `mul` doesn't care about signedness.** The low 32 bits of a product are the same whether the operands are read as signed or unsigned. Only the high half changes. `mdu_decode` still marks `mul` as signed × signed, but it would give the same low word either way.

The high half really does differ. For the same bits `a = b = 0xFFFFFFFF`:

| Op | `a` read as | `b` read as | Full product | High word |
|---|---|---|---|---|
| `mulh`   | -1 | -1 | `+1` = `0x0000_0000_0000_0001` | `0x00000000` |
| `mulhsu` | -1 | 2^32 − 1 | `-(2^32 − 1)` = `0xFFFF_FFFF_0000_0001` | `0xFFFFFFFF` |
| `mulhu`  | 2^32 − 1 | 2^32 − 1 | `0xFFFF_FFFE_0000_0001` | `0xFFFFFFFE` |

---

## 2. One multiplier for all four ops

Instead of building separate signed, unsigned and mixed multipliers, each operand is **widened to 33 bits** first (`mul_widen.sv`):

```
a_ext = {a_signed & a[31], a}       // sign-extend if signed, zero-extend if not
b_ext = {b_signed & b[31], b}
prod  = $signed(a_ext) * $signed(b_ext)     // 33 × 33 → 66 bits
```

- A **signed** operand gets its sign bit copied into bit 32, so its 33-bit signed value is the same number.
- An **unsigned** operand gets a `0` in bit 32, so even `0xFFFFFFFF` becomes the positive number 2^32 − 1.

Every operand is then a correct 33-bit **signed** number, and one signed multiplier gives the right product for all four combinations.

**Picking the result.** The true product of two 32-bit numbers always fits in 64 bits, so bits `[65:64]` of the 66-bit product are only sign extension and are never used:

```
result = take_high ? prod[63:32] : prod[31:0]
```

**Example: `mulhsu(-1, 0x80000000)`**

| | Bits | Value |
|---|---|---|
| `a_ext` | `1_FFFF_FFFF` | -1 |
| `b_ext` | `0_8000_0000` | +2^31 |
| `prod[63:0]` | `0xFFFF_FFFF_8000_0000` | -2^31 |
| result (high) | `0xFFFFFFFF` | |

**Why this way.** It costs 1 extra bit on each input of the multiplier. In return, there is one multiplier and no sign-correction logic after it. Correcting a 32 × 32 unsigned product for signed operands would need extra adders on the high half.

---

## 3. Interface

`mul_top.sv`. It has the same handshake style as `div_top`, so the MDU can treat both units the same way:

| Port | Width | Dir | Meaning |
|---|---|---|---|
| `clk_i` | 1 | in | Clock |
| `rst` | 1 | in | Active-high reset (clears the valid bits) |
| `flush_i` | 1 | in | Drop everything in flight |
| `in_valid_i` | 1 | in | The core has a multiply for the unit |
| `in_ready_o` | 1 | out | The unit can take it this cycle |
| `a_signed`, `b_signed` | 1 | in | Treat `a` / `b` as signed (from `mdu_decode`) |
| `take_high` | 1 | in | 1 = high word (`mulh*`), 0 = low word (`mul`) |
| `a_i`, `b_i` | 32 | in | Operands |
| `tag_i` | 5 | in | Tag that travels with the operation |
| `out_valid_o` | 1 | out | `result_o` / `tag_o` hold a finished result |
| `out_ready_i` | 1 | in | The core takes the result |
| `result_o` | 32 | out | Selected 32 bits of the product |
| `tag_o` | 5 | out | The tag given with this operation |
| `busy_o` | 1 | out | An operation is somewhere in the pipeline |

An operation is accepted on the edge where `in_valid_i && in_ready_o`, and a result is handed over on the edge where `out_valid_o && out_ready_i`.

---

## 4. Pipeline overview

```
 a_i, b_i, a_signed, b_signed      take_high, tag_i, in_valid_i
        │                                   │
   mul_widen × 2  (33-bit a_ext, b_ext)     │
        │                                   │
 ┌──────▼───────────────────────────────────▼──────┐
 │ mul_s1_reg (S1): valid, tag, take_high, a_ext, b_ext │
 └──────┬───────────────────────────────────────────┘
        │
   mul_signed_multiply  (33 × 33 → 66-bit product)
        │
   result mux: take_high ? prod[63:32] : prod[31:0]
        │
 ┌──────▼───────────────────────────────────────────┐
 │ mul_s2_reg (S2): valid, tag, result               │
 └──────┬───────────────────────────────────────────┘
        ▼
  result_o, tag_o, out_valid_o

  advance = ~valid_s2 | out_ready_i   → enables S1 and S2, and is in_ready_o
```

The operands are widened in the cycle they arrive. The full multiply and the high/low select happen between S1 and S2. The registers are named `S1` / `S2` rather than after pipeline stages, so they don't get confused with the core's `_F` / `_D` / `_E` / `_M` / `_W` stage names.

---

## 5. Block by block

### 5.1 Widen (`mul_widen`)

`out = {in[31] & in_signed, in}`. One copy for each operand, done combinationally before S1, so S1 stores the 33-bit values ready for the multiplier.

### 5.2 First pipeline register (`mul_s1_reg`, S1)

- Stores `valid`, `tag`, `take_high` and the two widened operands.
- Loads on `advance`. On `rst` or `flush_i`, only `valid_s1` is cleared. The data bits don't need clearing, because nothing reads them while `valid` is 0.
- `valid_s1` is loaded with `in_valid_i`, so a cycle with no operation puts a bubble (`valid = 0`) into S1.

### 5.3 Multiply (`mul_signed_multiply`)

`prod = a_ext_signed * b_ext_signed`, with both ports declared `signed`, so the tools build a signed multiplier. Writing `*` lets synthesis map it onto the FPGA's DSP blocks instead of building it from logic cells.

### 5.4 Result select (in `mul_top`)

`take_high_s1 ? product[63:32] : product[31:0]`. Bits `[65:64]` are left unused (a Verilator `UNUSED` warning, turned off around `product`).

### 5.5 Second pipeline register (`mul_s2_reg`, S2)

- Stores `valid`, `tag` and the 32-bit result, and drives `out_valid_o`, `tag_o` and `result_o` straight from its registers.
- Same rules as S1: loads on `advance`, and only `valid_s2` is cleared by `rst` / `flush_i`.

**Why the result is registered.** The multiply is the longest path in the unit. Putting S2 after it means the result leaves the unit straight from a flip-flop, so the core's writeback logic doesn't add to the multiplier's delay.

---

## 6. Stalls, flushes and timing

### Back-pressure: `advance`

```
advance    = ~valid_s2 | out_ready_i
in_ready_o = advance
```

The pipeline moves forward when S2 is empty, or when the core is taking S2's result this cycle. If S2 holds a result and the core isn't ready, `advance = 0`, and **both** registers hold, so nothing is lost or overwritten. `in_ready_o` drops at the same time, so the core can't push a new operation into a full pipeline.

This is the simplest correct scheme. One limitation: if S2 is full and S1 is empty, a new operation still can't enter S1 until S2 drains, even though there would be room.

### Flush

`flush_i` clears `valid_s1` and `valid_s2`, so every operation in flight is dropped and no stale result comes out afterwards. A new operation can be accepted in the next cycle.

### `busy_o`

`busy_o = valid_s1 | valid_s2`: high whenever an operation is still in the unit. The testbench checks every cycle that `busy_o` is exactly "something is in flight".

### Timing

| | Value |
|---|---|
| Latency | **2 cycles**: accepted into S1 on one edge, in S2 (`out_valid_o`) on the next |
| Throughput | **1 operation per cycle** while `out_ready_i` stays high |
| On a stall | S1 and S2 hold, `in_ready_o = 0` |

Compared with the divider (18 cycles, one at a time), the multiplier can keep up with back-to-back multiplies. That matters because multiplies are much more common than divides.

---

## 7. Shared decode and parameters

`mdu_decode.sv` gained two outputs for the multiplier:

| Output | Logic | Meaning |
|---|---|---|
| `is_mul` | `op` is `MUL`, `MULH`, `MULHSU` or `MULHU` | Send to `mul_top`, not `div_top` |
| `take_high` | `op != MUL` | High word wanted |

`a_signed` / `b_signed` already covered the multiply ops (`mulhsu` = `a` signed, `b` unsigned).

`mdu_pkg.sv`:

| Name | Value | Meaning |
|---|---|---|
| `EXT_WIDTH` | `DATA_WIDTH + 1` = 33 | Widened operand width |

The shared divider constants (`DATA_WIDTH`, `REM_WIDTH`, …) are now wrapped in `/* verilator lint_off UNUSED */`, because when one unit is tested on its own, the other unit's constants are unused and `-Wall` would fail. `EXT_WIDTH` is outside that block, so it still gives an `UNUSED` warning when a module that doesn't use it (e.g. `mdu_decode`) is linted on its own.

`rtl/mdu/mdu_top.sv` has been created as an empty module. It will hold `mdu_decode`, `mul_top` and `div_top` together.

---

## 8. File map

| File | What it is |
|---|---|
| `rtl/mdu/mul/mul_top.sv` | Top level: widen, S1, multiply, select, S2, `advance` |
| `rtl/mdu/mul/mul_widen.sv` | 32 → 33-bit sign/zero extend |
| `rtl/mdu/mul/mul_s1_reg.sv` | S1: valid, tag, `take_high`, widened operands |
| `rtl/mdu/mul/mul_signed_multiply.sv` | 33 × 33 signed multiply |
| `rtl/mdu/mul/mul_s2_reg.sv` | S2: valid, tag, result |
| `rtl/mdu/common/mdu_pkg.sv` | Shared constants, now with `EXT_WIDTH` |
| `rtl/mdu/common/mdu_decode.sv` | Shared decode, now with `is_mul`, `take_high` |
| `rtl/mdu/mdu_top.sv` | Empty for now |
| `tests/tb/mdu/mul/mul_top_tb.cpp`, `verify_mul_top.sh` | `mul_top` testbench (GoogleTest + Verilator) |

---

## 9. Verification

The testbench checks results against a **reference model using host 64-bit arithmetic**, and uses a **scoreboard**. Every accepted operation is queued with its expected result and tag, and every result handed over is checked against the front of the queue. This catches lost, duplicated or out-of-order results, not just wrong values. While an operation isn't being offered, the testbench puts junk on the inputs, so it would catch the unit reading an input it shouldn't.

| Test | What it checks |
|---|---|
| `ResetState` | After reset: `in_ready_o = 1`, `out_valid_o = 0`, `busy_o = 0` |
| `BasicSigns` | `±6 × ±7`, `0 × -1`, `1 × -1` for all 4 ops |
| `Corners` | Every pair from `{0, 1, 2, -1, -2, INT_MIN, INT_MAX, 0x80000001}` for all 4 ops (256 cases) |
| `SignednessMatters` | The same bits giving different high words: `-1 × -1`, `INT_MIN × INT_MIN`, and `mulhsu` with negative `a` and large unsigned `b` |
| `BackToBackThroughput` | 200 operations, one every cycle, with no stall, and each result exactly 2 cycles later |
| `StallHoldsResult` | With `out_ready_i = 0`: S2's result and tag hold for 6 cycles, `in_ready_o = 0`, nothing lost or duplicated when the core is ready again |
| `FlushClearsPipeline` | Flush with 2 operations in flight: no stale results, and the next operation works |
| `RandomScoreboard` | 50 000 cycles of random operations (25% corner values), random `out_ready_i` (60%), and occasional flushes |

Every cycle, it also checks that `busy_o` equals "the scoreboard isn't empty", and that the latency is 2.

<p align="center">
  <img src="images/mul_top_verify_pass.png" alt="mul_top testbench: 8 tests passed" width="700">
</p>

All 8 tests pass. They were rerun with the current (uncommitted) `mdu_pkg.sv` and `mdu_decode.sv` changes, and `div_top`'s 13 tests also still pass with them.

### How to run

```bash
cd tests/tb/mdu/mul
./verify_mul_top.sh
```

---

**Next:** `mdu_top`: put `mdu_decode`, `mul_top` and `div_top` together behind one interface, send each op to the right unit with `is_mul`, and pick which unit's result goes back to the core.
