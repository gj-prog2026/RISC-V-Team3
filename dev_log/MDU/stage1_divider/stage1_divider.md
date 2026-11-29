# Stage 1: Divider (RV32M `div`, `divu`, `rem`, `remu`)

The divider is the first half of our MDU (multiply/divide unit for the RV32M extension). It is a multi-cycle, iterative unit: it takes one operation, works on it for a number of cycles, and hands the result back with a valid/ready handshake. This page explains what it computes, how the algorithm works, and why each block is designed the way it is.

| Section | Summary |
|---|---|
| [1](#1-what-the-unit-does) | The four divide instructions and the RISC-V special cases |
| [2](#2-algorithm-non-restoring-division) | Non-restoring division, with a worked example |
| [3](#3-interface) | `div_top` ports and the valid/ready handshake |
| [4](#4-block-overview) | How the blocks connect |
| [5](#5-block-by-block) | Each module and the design decisions behind it |
| [6](#6-fsm-and-timing) | States, latency and throughput |
| [7](#7-parameters-mdu_pkgsv) | `mdu_pkg` |
| [8](#8-file-map) | Where everything is |
| [9](#9-verification) | Testbenches and results |

---

## 1. What the unit does

| Instruction | `funct3` | Result |
|---|---|---|
| `div`  | `100` | signed quotient, rounded towards zero |
| `divu` | `101` | unsigned quotient |
| `rem`  | `110` | signed remainder (sign follows the **dividend**) |
| `remu` | `111` | unsigned remainder |

RISC-V never traps on division. Instead, the spec fixes the result for the two awkward cases:

| Case | Quotient | Remainder |
|---|---|---|
| Divide by zero (`b = 0`) | all ones (`-1` signed, `2^32 - 1` unsigned) | `a` |
| Signed overflow (`a = -2^31`, `b = -1`) | `-2^31` | `0` |

Quotient and remainder always satisfy `a = q × b + r`, with `|r| < |b|` and `r` having the same sign as `a`. For example, `-7 / 2 = -3` remainder `-1`, and `7 / -2 = -3` remainder `+1`.

---

## 2. Algorithm: non-restoring division

The divider works on **magnitudes**. It takes `|a|` and `|b|`, divides them as unsigned numbers one quotient bit at a time, and fixes the signs at the end.

**Restoring vs non-restoring.** Long division in binary subtracts the divisor from the partial remainder at every step. If the result goes negative, *restoring* division adds the divisor straight back before the next step, which costs a second adder (or a second cycle). *Non-restoring* division keeps the negative remainder and makes up for it in the next step: if the remainder is negative, the next step **adds** the divisor instead of subtracting it. Each step is then a single add-or-subtract, and only the final remainder may need one correction.

One step (`div_step.sv`), with `w` = partial remainder (33-bit, signed) and `xq` = the dividend bits still to bring down, with quotient bits shifted in at the bottom:

```
double = {w[31:0], xq[31]}          // shift w left, bring down the next dividend bit
sum    = w < 0 ? double + |b|       // last step went negative: add back
               : double - |b|       // otherwise: subtract
q      = (sum >= 0)                 // new quotient bit
w      = sum
xq     = {xq[30:0], q}              // shift xq left, new quotient bit at the LSB
```

After 32 steps, `xq` holds the quotient and `w` holds the remainder. If `w` ended negative, it is one `|b|` too small, so the final fix-up is `w + |b|`.

**Why `w` is 33 bits.** It needs to hold values in the range `-|b|` to `+|b|` after a step, and `2·w + 1` before it, so one extra bit is needed for the sign (`REM_WIDTH = DATA_WIDTH + 1`).

**Why `xq` is shared.** The dividend bits are used up from the top at the same rate the quotient bits arrive at the bottom, so one 32-bit register holds both. This saves a 32-bit register.

### Worked example (4-bit): 7 / 2

`|a| = 0111`, `|b| = 0010`, start with `w = 0`, `xq = 0111`.

| Step | `w` before | `double` | Operation | `sum` = new `w` | `q` | `xq` after |
|---|---|---|---|---|---|---|
| 1 | 0 | `0` | `0 - 2` | -2 | 0 | `1110` |
| 2 | -2 | `-3` | `-3 + 2` | -1 | 0 | `1100` |
| 3 | -1 | `-1` | `-1 + 2` | 1 | 1 | `1001` |
| 4 | 1 | `3` | `3 - 2` | 1 | 1 | `0011` |

The quotient is `0011 = 3`. The remainder is `1`, which isn't negative, so no fix-up is needed. `7 = 3 × 2 + 1` ✓.

---

## 3. Interface

`div_top.sv`:

| Port | Width | Dir | Meaning |
|---|---|---|---|
| `clk_i` | 1 | in | Clock |
| `rst` | 1 | in | Active-high reset (FSM and counter only) |
| `flush_i` | 1 | in | Cancel the operation in flight (e.g. the instruction was on a wrong path) |
| `in_valid_i` | 1 | in | The core has an operation for the divider |
| `in_ready_o` | 1 | out | The divider can accept one (only in `IDLE`) |
| `is_rem` | 1 | in | 1 = `rem`/`remu`, 0 = `div`/`divu` |
| `a_signed`, `b_signed` | 1 | in | Treat `a` / `b` as signed (from `mdu_decode`) |
| `a_i`, `b_i` | 32 | in | Dividend and divisor |
| `tag_i` | 5 | in | Tag that travels with the operation (e.g. destination register) |
| `out_valid_o` | 1 | out | `result_o` / `tag_o` hold a finished result (only in `DONE`) |
| `out_ready_i` | 1 | in | The core takes the result |
| `result_o` | 32 | out | Quotient or remainder |
| `tag_o` | 5 | out | The tag given with this operation |
| `busy_o` | 1 | out | High whenever not in `IDLE`, so the hazard unit can stall |

**Handshake.** An operation is accepted on the clock edge where `in_valid_i && in_ready_o`. All inputs are captured at that edge, so the core can change them straight after. The result is handed back on the edge where `out_valid_o && out_ready_i`. Until then, `result_o` and `tag_o` are held, so the core can stall without losing the result.

**Why a tag.** The divider takes many cycles, so the core needs to know which instruction a result belongs to when it comes back. The tag (5 bits, enough for a register number) is captured at the handshake and comes out with the result.

`mdu_decode.sv` turns the `funct3` op (`mdu_pkg::mdu_op`) into `is_rem`, `a_signed` and `b_signed`. It is shared with the [multiplier](../stage2_multiplier/stage2_multiplier.md), which also uses its `is_mul` and `take_high` outputs.

---

## 4. Block overview

```
               a_i, b_i, a_signed, b_signed, is_rem, tag_i
                                  │
     ┌────────────────────────────┼────────────────────────────┐
     │ PRE (combinational, in the handshake cycle)              │
     │  div_zero_detect → b_zero                                │
     │  div_sign_logic  → a_neg, b_neg, neg_quot, neg_rem       │
     │  div_negate ×2   → |a|, |b|                              │
     │  div_special_case→ is_special, special_result            │
     └──────────────┬─────────────────────────────┬─────────────┘
                    │ loop_load                   │ special_take
                    ▼                             │ (skip the loop)
           ┌──────────────────┐                   │
           │ div_loop_reg (R1) │◄──┐              │
           │ w, xq, |b|, signs,│   │ loop_iter    │
           │ is_rem, tag       │   │              │
           └────────┬──────────┘   │              │
                    ▼              │              │
           div_step → div_step ────┘ (UNROLL = 2 steps per cycle)
                    │
                    ▼  (POST)
           div_post: remainder fix-up, sign correction, pick q or r
                    │                             │
                    ▼                             ▼
           ┌─────────────────────────────────────────────┐
           │ div_out_reg (R2): result_o, tag_o           │
           └─────────────────────────────────────────────┘
                      div_fsm drives loop_load, loop_iter,
                      out_load, special_take, valid/ready/busy
```

---

## 5. Block by block

### 5.1 Zero detect and sign logic (`div_zero_detect`, `div_sign_logic`)

- `b_zero = (b == 0)`.
- `a_neg = a_signed & a[31]` and `b_neg = b_signed & b[31]`. These are different from the raw sign bits: for `divu`, `0xFFFFFFFF` is a large positive number, not `-1`.
- `neg_quot = (a_neg ^ b_neg) & ~b_zero`: the quotient is negative when the signs differ. For divide by zero the result must be all ones whatever the signs, so the flip is turned off.
- `neg_rem = a_neg`: the remainder takes the sign of the dividend only.

### 5.2 Absolute values (`div_negate`)

`out = neg ? ~in + 1 : in`. The same module is used four times: twice in PRE to make `|a|`, `|b|`, and twice in POST to put the signs back on the quotient and remainder.

**The overflow case needs no special logic.** For `-2^31 / -1`, `|a|` is `0x80000000` (as an unsigned number it is `2^31`, which is correct), and `|b| = 1`. The loop gives `q = 0x80000000`, and `neg_quot = 0` because both signs are negative. The result is `0x80000000 = -2^31`, which is exactly what the spec asks for, and the remainder is `0`.

### 5.3 Early out (`div_special_case`)

If the answer is known without dividing, the loop is skipped:

| Condition | Quotient | Remainder |
|---|---|---|
| `b = 0` | all ones | `a` |
| `|a| < |b|` | `0` | `a` |

In both cases the remainder is `a` itself, the **raw** value and not `|a|`, so its sign is already correct.

**Why.** Divide by zero needs a fixed result anyway, and `|a| < |b|` is common in real code (e.g. `x % n` when `x` is already small). Both now take 1 cycle instead of 18. The compare uses magnitudes, so it works for signed and unsigned: for example, `-1 / 2` (signed) is special, but `0xFFFFFFFF / 2` (unsigned) is not.

### 5.4 Loop register (`div_loop_reg`, R1)

- On `loop_load` (the handshake cycle): `w = 0`, `xq = |a|`, `divisor = |b|`, and the side signals `neg_quot`, `neg_rem`, `is_rem`, `tag` are captured.
- On `loop_iter` (every `ITER` cycle): only `w` and `xq` change. The divisor and side signals are held until POST.
- No reset: these registers are only read in `ITER` and `POST`, and `loop_load` always writes them before that.

Capturing everything at the handshake is what lets the core change the inputs straight after. The testbench checks this by putting junk on every input after the handshake.

### 5.5 Step chain (`div_step`, unrolled)

`div_top` builds `UNROLL` copies of `div_step` in a chain with a `generate` loop:

```
R1 → div_step → div_step → back into R1     (UNROLL = 2)
```

So each cycle does 2 quotient bits, and 32 bits take **16 cycles** instead of 32. Making `UNROLL` bigger makes the divider faster, but the chain of adders between registers gets longer, which lowers the maximum clock frequency. 2 is a middle ground. `UNROLL` must divide 32 exactly.

### 5.6 Post (`div_post`)

Runs in the `POST` cycle, after the last step:

1. **Fix-up:** if the final `w` is negative, add `|b|` once.
2. **Signs:** negate the remainder if `neg_rem`, and the quotient if `neg_quot`.
3. **Select:** output the remainder if `is_rem`, otherwise the quotient.

**Why a separate POST cycle.** The fix-up adder and the two negations come after the last step, so doing them in the same cycle as the last iteration would add three adders to the longest path. A separate cycle costs 1 extra cycle of latency but keeps the clock fast.

### 5.7 Output register (`div_out_reg`, R2)

Loads on `out_load`:
- in `POST`: `div_post`'s result and `tag_L` from R1;
- in the handshake cycle of an early out (`special_take`): `special_result` and `tag_i` straight from the inputs, because R1 was never loaded.

It then holds its value through `DONE` until the core takes it.

---

## 6. FSM and timing

`div_fsm.sv` has four states:

| State | What happens | Next state |
|---|---|---|
| `IDLE` | `in_ready_o = 1`, `busy_o = 0`. On `in_valid_i`: `loop_load` (normal) or `special_take` + `out_load` (early out). Counter loaded with 16. | `ITER` (normal), `DONE` (early out), else `IDLE` |
| `ITER` | `loop_iter`: 2 steps per cycle, counter counts down | `POST` when the counter reaches 1 |
| `POST` | `out_load` (fix-up, signs, select into R2) | `DONE` |
| `DONE` | `out_valid_o = 1`, result held | `IDLE` when `out_ready_i` |

`flush_i` sends the FSM to `IDLE` from any state, so a cancelled operation never produces `out_valid_o`.

| | Cycles from the handshake edge to `out_valid_o` |
|---|---|
| Normal | **18** = 1 (handshake) + 16 (`ITER`) + 1 (`POST`) |
| Early out (`b = 0` or `|a| < |b|`) | **1** |

**Throughput:** one operation at a time. `in_ready_o` is only high in `IDLE`, so a new operation can be accepted in the cycle after the result is taken. While the divider is busy, `busy_o` tells the hazard unit to stall any instruction that needs the result.

---

## 7. Parameters (`mdu_pkg.sv`)

| Name | Value | Meaning |
|---|---|---|
| `mdu_op` | enum, `funct3` order | `MUL` … `MULHU` (`000`–`011`), `DIV` … `REMU` (`100`–`111`) |
| `DATA_WIDTH` | 32 | Operand width |
| `REM_WIDTH` | 33 | Partial remainder: one extra bit for the sign |
| `QUOT_WIDTH` | 32 | Quotient bits |
| `DIV_ITERS` | 32 | Steps needed (one quotient bit each) |
| `TAG_WIDTH` | 5 | Tag width |
| `UNROLL` (parameter of `div_top` / `div_fsm`) | 2 | Steps per cycle, so `ITER` lasts `32 / UNROLL = 16` cycles |

---

## 8. File map

| File | What it is |
|---|---|
| `rtl/mdu/common/mdu_pkg.sv` | Op enum and widths |
| `rtl/mdu/common/mdu_decode.sv` | `funct3` op → `is_rem`, `a_signed`, `b_signed` (+ `is_mul`, `take_high` for the multiplier) |
| `rtl/mdu/div/div_top.sv` | Top level: wires everything, `generate` loop for the step chain |
| `rtl/mdu/div/div_fsm.sv` | `IDLE` / `ITER` / `POST` / `DONE`, counter, handshake |
| `rtl/mdu/div/div_zero_detect.sv` | `b == 0` |
| `rtl/mdu/div/div_sign_logic.sv` | `a_neg`, `b_neg`, `neg_quot`, `neg_rem` |
| `rtl/mdu/div/div_negate.sv` | Two's-complement negate (used 4 times) |
| `rtl/mdu/div/div_special_case.sv` | Early-out decision and result |
| `rtl/mdu/div/div_loop_reg.sv` | R1: loop state and side signals |
| `rtl/mdu/div/div_step.sv` | One non-restoring step |
| `rtl/mdu/div/div_post.sv` | Remainder fix-up, sign correction, select |
| `rtl/mdu/div/div_out_reg.sv` | R2: held result and tag |
| `tests/tb/mdu/div/div_top_tb.cpp`, `verify_div_top.sh` | `div_top` testbench (GoogleTest + Verilator) |
| `tests/tb/mdu/div/div_special_case_tb.cpp`, `verify_div_special_case.sh` | `div_special_case` testbench |

---

## 9. Verification

Both testbenches use GoogleTest with Verilator, and check results against a **reference model built from host C++ `/` and `%`**, with the two RISC-V special cases written in by hand.

### `div_top` (13 tests)

| Test | What it checks |
|---|---|
| `ResetState` | After reset: `in_ready_o = 1`, `out_valid_o = 0`, `busy_o = 0` |
| `SignCombinations` | `±10 / ±3` for `div` and `rem`, plus `7 / -2` and `-7 / 2` (remainder sign follows the dividend) |
| `ExactAndEqual` | Exact division (remainder 0), equal magnitudes (not an early out), `/1`, `5 / -5 = -1` |
| `DivideByZero` | All 4 ops × 7 dividends: quotient all ones, remainder `a`, latency 1 |
| `Overflow` | `-2^31 / -1` for all 4 ops, and `-2^31` by `1`, `-2`, `3` |
| `EarlyOut` | `|a| < |b|` cases, plus cases that must *not* early out (`-7 / 3`, unsigned `0xFFFFFFFF / 2`) |
| `BusyAndReadyDuringIter` | `busy_o = 1`, `in_ready_o = 0`, `out_valid_o = 0` throughout `ITER` |
| `HoldUntilReady` | With `out_ready_i = 0`, the result and tag stay the same for 10 cycles |
| `SpecialHoldUntilReady` | An early-out result isn't overwritten by `div_post` while waiting |
| `FlushMidIter` | Flush during `ITER`: back to `IDLE`, and no stale result appears in the next 30 cycles |
| `FlushInDone` | Flush while holding a result drops it |
| `BackToBackTags` | Consecutive operations come back with the right tags |
| `Random` | 20 000 random operations (over 1000 each of early out and normal) |

Every check also confirms the **tag** and the **latency** (18 normal, 1 early out). After the handshake, the testbench puts junk on all inputs, so it would catch the divider reading an input after the handshake.

<p align="center">
  <img src="images/div_verify_div_top_pass.png" alt="div_top testbench: 13 tests passed" width="700">
</p>

### `div_special_case` (6 tests)

| Test | What it checks |
|---|---|
| `DivideByZero` | Every divide op bypasses: quotient all ones, remainder `a` |
| `EarlyOutSmallDividend` | `|a| < |b|`: quotient 0, remainder = raw `a` (two's complement, not the magnitude) |
| `NotSpecial` | Cases that must go through the loop: `-7 / 3`, `5 / -5`, overflow, unsigned large `a` |
| `SignednessMatters` | The same bits (`0xFFFFFFFF / 2`) are special as `div` but not as `divu` |
| `MulOpsNeverSpecial` | Multiply ops never take the bypass |
| `Random` | Random operands, biased towards interesting values |

<p align="center">
  <img src="images/div_verify_special_case_pass.png" alt="div_special_case testbench: 6 tests passed" width="700">
</p>

### How to run

```bash
cd tests/tb/mdu/div
./verify_div_top.sh
./verify_div_special_case.sh
```

---

[Next: stage 2, multiplier →](../stage2_multiplier/stage2_multiplier.md)
