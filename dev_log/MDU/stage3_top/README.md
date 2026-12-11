# Stage 3: MDU top (`mdu_top`)

[← Previous: stage 2, multiplier](../stage2_multiplier/stage2_multiplier.md)

`mdu_top` puts the [divider](../stage1_divider/stage1_divider.md) and the [multiplier](../stage2_multiplier/stage2_multiplier.md) behind one interface, so the core sees a single MDU for all eight RV32M instructions. It decodes the op, sends it to the right unit, and picks which unit's result goes back to the core. This page explains the interface, the routing and output choice, why results can come back out of order, and how it was tested.

| Section | Summary |
|---|---|
| [1](#1-what-the-unit-does) | One unit for all eight RV32M ops |
| [2](#2-interface) | `mdu_top` ports |
| [3](#3-block-overview) | Decode, the two units, the output mux |
| [4](#4-input-routing) | Sending each op to the right unit, and `in_ready_o` |
| [5](#5-output-arbitration) | Both units finished at once: multiplier first |
| [6](#6-out-of-order-results-and-tags) | Why results can come back out of order, and what the core must do |
| [7](#7-flush-busy-and-timing) | Flush, `busy_o`, latency |
| [8](#8-file-map) | Where everything is |
| [9](#9-verification) | Testbench, the `RandomMix` failure and its fix, results |
| [10](#10-next-steps-connecting-to-the-core) | Connecting the MDU to the core |

---

## 1. What the unit does

| `op_i` (`funct3`) | Instruction | Unit | Latency |
|---|---|---|---|
| `000` | `mul`    | multiplier | 2 |
| `001` | `mulh`   | multiplier | 2 |
| `010` | `mulhsu` | multiplier | 2 |
| `011` | `mulhu`  | multiplier | 2 |
| `100` | `div`    | divider | 18 (1 on an early out) |
| `101` | `divu`   | divider | 18 (1 on an early out) |
| `110` | `rem`    | divider | 18 (1 on an early out) |
| `111` | `remu`   | divider | 18 (1 on an early out) |

The core only has to pass the `funct3` of the instruction (`mdu_pkg::mdu_op`), the two operands and a tag. All the signed/unsigned and high/low decoding happens inside.

---

## 2. Interface

`mdu_top.sv` has the same valid/ready handshake as the two units, with `op_i` replacing their separate control inputs:

| Port | Width | Dir | Meaning |
|---|---|---|---|
| `clk_i` | 1 | in | Clock |
| `rst` | 1 | in | Active-high reset |
| `flush_i` | 1 | in | Drop every operation in flight in both units |
| `in_valid_i` | 1 | in | The core has an MDU operation |
| `in_ready_o` | 1 | out | The unit that `op_i` goes to can take it this cycle |
| `op_i` | 3 | in | `mdu_op` (`funct3`) |
| `a_i`, `b_i` | 32 | in | `rs1`, `rs2` values |
| `tag_i` | 5 | in | Tag that travels with the operation |
| `out_valid_o` | 1 | out | A result is ready (from either unit) |
| `out_ready_i` | 1 | in | The core takes the result |
| `result_o` | 32 | out | The result |
| `tag_o` | 5 | out | The tag of the operation this result belongs to |
| `busy_o` | 1 | out | Either unit has an operation in flight |

Parameter: `UNROLL` (default 2), passed through to `div_top`.

---

## 3. Block overview

```
        op_i ──► mdu_decode ──► is_mul, is_rem, a_signed, b_signed, take_high
                                   │
   in_valid_i ──┬── & ~is_mul ──► div_top ──► div_valid, div_result, div_tag, div_busy
                │                    ▲ div_out_ready = out_ready_i & ~mul_valid
                │
                └── &  is_mul ──► mul_top ──► mul_valid, mul_result, mul_tag, mul_busy
                                     ▲ mul_out_ready = out_ready_i

   in_ready_o  = is_mul ? mul_in_ready : div_in_ready

   out_valid_o = mul_valid | div_valid
   result_o    = mul_valid ? mul_result : div_result
   tag_o       = mul_valid ? mul_tag    : div_tag
   busy_o      = mul_busy | div_busy
```

`a_i`, `b_i`, `tag_i`, `a_signed` and `b_signed` go to both units. Only the one whose `in_valid` is high accepts the operation.

---

## 4. Input routing

```
div_in_valid = in_valid_i & ~is_mul
mul_in_valid = in_valid_i &  is_mul
in_ready_o   = is_mul ? mul_in_ready : div_in_ready
```

`in_ready_o` depends on **which unit the offered op goes to**, not on the MDU as a whole. While the divider is working on a `div` (18 cycles), another `div` or `rem` gets `in_ready_o = 0` and has to wait, but a `mul` gets `in_ready_o = 1` and goes straight into the multiplier. The multiplier isn't held up by a slow divide.

`in_ready_o` is combinational from `op_i`, so the core has to drive `op_i` in the same cycle it checks `in_ready_o`.

---

## 5. Output arbitration

Both units can have a result ready in the same cycle, for example a `mul` issued while a `div` is waiting in `DONE`. There is only one result port, so the multiplier always goes first:

```
mul_out_ready = out_ready_i
div_out_ready = out_ready_i & ~mul_valid
```

- **The multiplier has priority.** If both are valid, the core sees the multiplier's result and tag.
- **The divider's result isn't lost.** The divider stays in `DONE` holding its result until `div_out_ready` goes high, which is the first cycle the multiplier has nothing to hand over.

**Why the multiplier and not the divider.** The multiplier is a pipeline. If its output is blocked, `advance = 0` and the whole pipeline stops, so every multiply behind it is delayed too. The divider only ever holds one result, so making it wait costs one operation, not a pipeline of them.

**Limitation: starvation.** If the core sends a multiply every cycle and always takes the results, `mul_valid` never drops, and a finished divide could wait forever. That's accepted for now, because divides are rare and back-to-back multiplies for that long are unlikely. A fix, if it's ever needed, is to give the divider priority after it has waited a few cycles.

---

## 6. Out-of-order results and tags

Because the multiplier is much faster than the divider, **a later instruction can finish first**:

| Cycle | Event |
|---|---|
| 0 | `div` accepted (tag A), goes into the divider |
| 1 | `mul` accepted (tag B), goes into the multiplier |
| 3 | `mul` result comes out with tag B |
| 18 | `div` result comes out with tag A |

So the core **must use `tag_o`**, not the order it sent the instructions, to know which result this is. Typically the tag is the destination register number, so `tag_o` says which register to write.

For that to work, the core has to make sure **two operations in flight never share a tag**. If the tag is `rd`, that means stalling a second MDU instruction that writes the same `rd` as one still in flight. Otherwise the two results couldn't be told apart, and the older one could overwrite the newer. This is the scoreboard check planned for the hazard unit.

---

## 7. Flush, busy and timing

- **Flush:** `flush_i` goes to both units. The divider returns to `IDLE` and the multiplier clears both its valid bits, so no stale result comes out afterwards.
- **`busy_o = div_busy | mul_busy`:** high while anything is in flight in either unit.

| Op | Cycles from the handshake edge to `out_valid_o` (if not held up by the other unit) |
|---|---|
| multiply | 2 |
| divide, normal | 18 |
| divide, early out (`b = 0` or `\|a\| < \|b\|`) | 1 |

A divide's result can be delayed further by the arbitration in [section 5](#5-output-arbitration) if the multiplier has a result at the same time.

---

## 8. File map

| File | What it is |
|---|---|
| `rtl/mdu/mdu_top.sv` | Decode, routing, both units, output mux |
| `rtl/mdu/common/mdu_decode.sv` | `op` → `is_mul`, `is_rem`, `a_signed`, `b_signed`, `take_high` |
| `rtl/mdu/common/mdu_pkg.sv` | Shared types and widths |
| `rtl/mdu/div/` | Divider ([stage 1](../stage1_divider/stage1_divider.md)) |
| `rtl/mdu/mul/` | Multiplier ([stage 2](../stage2_multiplier/stage2_multiplier.md)) |
| `tests/tb/mdu/mdu_top_tb.cpp`, `verify_mdu_top.sh` | `mdu_top` testbench (GoogleTest + Verilator) |

---

## 9. Verification

The testbench checks every result against a **reference model using host maths** for all eight ops, including the RISC-V divide-by-zero and overflow rules. Results can come back out of order, so in-flight operations are kept in a **map keyed by tag** rather than a queue. Each result is checked against the entry with its tag, and the testbench also catches unknown tags, results that never arrive, and a tag reused while still in flight. Every cycle it checks that `busy_o` equals "something is in flight". When no operation is being offered, the inputs are filled with junk.

| Test | What it checks |
|---|---|
| `ResetState` | After reset: `in_ready_o = 1`, `out_valid_o = 0`, `busy_o = 0` |
| `AllOpsRouted` | All 8 ops × 5 dividends × 5 divisors (200 cases, including `INT_MIN`, `-1`, `0`): value, tag, and the latency of the unit it should go to |
| `InReadyFollowsRoutedUnit` | While the divider is busy, a `rem` gets `in_ready_o = 0` but a `mulhu` gets `in_ready_o = 1` and is accepted |
| `OutOfOrderCompletion` | A `div` then a `mul`: the `mul` comes out first, and both are matched by tag |
| `MultiplierPriorityAndHold` | A finished `divu` is waiting when a `mulh` finishes: the `mulh` is shown first, both hold for 5 cycles while the core isn't ready, then the `divu` result is still there |
| `FlushBothUnits` | Flush with a `rem` and two multiplies in flight: no stale results for 30 cycles, and the next `div` and `mulh` work |
| `RandomMix` | 60 000 cycles: random ops (50/50 multiply/divide), 25% corner operands, 20% small or zero divisors, random `out_ready_i` (65%), occasional flushes |

### The `RandomMix` failure

The first run failed in `RandomMix`, with every other test passing:

<p align="center">
  <img src="images/verify_mdu_top_randommix_fail.png" alt="mdu_top testbench: RandomMix failed, muls 4880 vs 5000" width="700">
</p>

```
Expected: (muls) > (5000), actual: 4880 vs 5000
```

This wasn't a wrong result: every value and tag had been checked and passed. It was the **coverage check** at the end of the test, which expects more than 5000 multiplies to have gone through.

**Why only 4880.** The test picks each op 50/50 multiply/divide and keeps offering an op until it's accepted, like a core that issues in order. When a divide is offered while the divider is still busy, it has to wait up to 18 cycles (plus however long the core takes the previous result), and nothing behind it can be offered in the meantime. So the divider sets the pace, and the multiply count can't get much higher than the divide count. In that run, 4880 multiplies and 4849 divides were accepted in 60 000 cycles. A threshold of 5000 was simply more than the test could produce.

**Fix.** The threshold was lowered to `muls > 3000`, which still checks that both units get plenty of traffic (with `divs > 1000` and at least one flush). The seed is fixed, so the run is repeatable: it always gives 4880 multiplies, 4849 divides and 54 flushes.

This also shows something about the design itself. If the core issues in order, one slow divide holds up any multiplies behind it, even though the multiplier is free.

### Results

All 7 tests pass:

<p align="center">
  <img src="images/verify_mdu_top_pass.png" alt="mdu_top testbench: 7 tests passed" width="700">
</p>

### How to run

```bash
cd tests/tb/mdu
./verify_mdu_top.sh
```

---

## 10. Next steps: connecting to the core

1. **Decode:** RV32M instructions are R-type with `opcode = 0110011` and `funct7 = 0000001`. The control unit needs to recognise them and send `funct3` as `op_i`, with `rs1`/`rs2` (after forwarding) as `a_i`/`b_i`.
2. **Tags:** use `rd` as `tag_i`, and write `result_o` to register `tag_o` when `out_valid_o && out_ready_i`.
3. **Hazards:** a scoreboard in the hazard unit. Stall an instruction that reads a register an MDU op is still computing (RAW), or writes one (WAW, so tags stay unique), and stall issue while `in_ready_o = 0`.
4. **Writeback port:** the MDU result and the normal pipeline result may both want to write the register file in the same cycle. Either add a second write port, or stall one of them, using `out_ready_i`.
5. **Flush:** connect `flush_i` to the branch/jump flush, but only for MDU ops that are on the wrong path. An op that was accepted before the branch is still a real instruction.
