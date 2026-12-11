# Stage 5: Conversion unit

[← Previous: stage 4, noncomp](../stage4_noncomp/README.md) · [FPU dev log index](../README.md)

The conversion unit handles `fcvt.s.w` / `fcvt.s.wu` (integer → float, **I2F**) and `fcvt.w.s` / `fcvt.wu.s` (float → integer, **F2I**). It is a **2-stage pipeline**: a result comes out 2 cycles after the handshake, and a new instruction can go in every cycle.

The conversion top is laid out like this:

![conv top structure](images/conv_top_structure.jpeg)

> **Status:** both lanes are done and verified. The I2F lane was built and verified on its own first. The F2I lane was then added next to it in `conv_top`, and the whole unit was re-verified (14/14 tests).

---

## 1. Interface

Same handshake as the other units (`in_valid_i` / `in_ready_o`, `out_valid_o` / `out_ready_i`, `flush_i`, `tag_i` / `tag_o`, `busy_o`, `status_o = {NV, DZ, OF, UF, NX}`). The differences:

| Port | Meaning |
|---|---|
| `operand_i` (32) | a single operand (rs1). Conversions only ever read one source, so there's no 3-element array. |
| `op_i` | `I2F` or `F2I` |
| `op_mod_i` | 0 = signed (`.w`), 1 = unsigned (`.wu`) |
| `rnd_mode_i` | real rounding mode, already resolved by the core |

| Instruction | `op_i` | `op_mod_i` | Source → destination |
|---|---|---|---|
| `fcvt.s.w`  | `I2F` | 0 | int regfile → FP regfile |
| `fcvt.s.wu` | `I2F` | 1 | int regfile → FP regfile |
| `fcvt.w.s`  | `F2I` | 0 | FP regfile → int regfile |
| `fcvt.wu.s` | `F2I` | 1 | FP regfile → int regfile |

`conv_decode` turns these into two control bits: `is_f2i = (op_i == F2I)` and `is_signed = ~op_mod_i`.

### 1.1 Overall structure

Both lanes read `operand_i` and compute in parallel every cycle. They share the pipeline control, the stage 1 register and the output register. `is_f2i` is registered with the instruction, and in stage 2 it picks which lane's result and flags go into the output register.

```
                 stage 1                     │ reg │          stage 2                │ reg │
           ┌─► I2F lane (sign, LZC, lshift) ─┤     ├─► I2F lane (field, fix, round) ─┐     │
operand ───┤                                 │     │                                 ├─mux─┤─► result_o, status_o
           └─► F2I lane (unpack, rshift)  ───┤     ├─► F2I lane (round, saturate)  ──┘  ▲  │
                                             │     │                                    │  │
is_f2i ──────────────────────────────────────┤     ├────────────────────────────────────┘  │
```

Running both lanes all the time costs some switching power. In return the control is trivial (no lane enables) and the critical path doesn't depend on which op it is.

---

## 2. I2F lane

```
          stage 1                                                 │ reg │        stage 2                          │ reg │
operand ─► i2f_sign ─► a_inv ─┬─► i2f_abs (+1) ─► a_abs ─┐        │     │                                         │     │
                              └─► fpu_lzc ─► lz_est ─────┼─► i2f_lshift ─► shifted ─┼─► i2f_field ─► mant, g, sticky ─┐   │
                                                         └─► i2f_exp ─► exp_est ────┼─►        exp_fix ─► i2f_fix ─► exp ─► i2f_rounder ─► result, NX
```

### 2.1 Sign and absolute value (`conv_i2f_sign`, `conv_i2f_abs`)

- `sa = is_signed & a[31]`: the value is only negative for a signed conversion with the MSB set. For `.wu` the MSB is just the top magnitude bit.
- The magnitude of a negative number is `~a + 1`. `conv_i2f_sign` does the inversion and `conv_i2f_abs` adds `sa`. So if `sa = 0` the value passes through unchanged and no second inversion is needed.

### 2.2 Leading-zero count in parallel with the +1 (`fpu_lzc`)

The LZC runs on **`a_inv`**, not on `a_abs`, so it doesn't have to wait for the +1 adder. The two run side by side, which keeps stage 1 shorter. The shared `fpu_lzc` from the FMA is reused with `WIDTH = 32`.

The cost is that the count is an **estimate**, but it can only be wrong in one way. For a negative input, `a_inv = |a| − 1`. That only has one more leading zero than `|a|` when `|a|` is an exact power of two (e.g. −8: `a_inv = 0111`, `|a| = 1000`). In that case the shift below goes 1 bit too far, and stage 2 fixes it.

### 2.3 Normalise and estimate the exponent (`conv_i2f_lshift`, `conv_i2f_exp`)

- `shifted = {1'b0, a_abs} << lz_est`, 33 bits wide. Normally the leading 1 lands on bit 31. The extra bit 32 catches the "shifted 1 too far" case.
- The leading 1 of `|a|` is at bit `p = 31 − lz`, so `|a| = 1.xxx × 2^p` and the exponent field is `127 + p = (127 + 31) − lz`. `CONV_EXP_OFFSET = EXP_BIAS + DATA_WIDTH − 1 = 158` is a constant from `fpu_pkg`, so this is a single subtraction.

### 2.4 Pipeline register

Stage 1 ends after the shifter and exponent estimate. Everything the rounder needs (`shifted`, `exp_est`, `sa`, `is_zero`, rounding mode, tag) is registered here.

### 2.5 Fields and exponent fix (`conv_i2f_field`, `conv_i2f_fix`)

From the 33-bit `shifted`:

| Bits | Use |
|---|---|
| `[32]` | `exp_fix`: 1 when the shift went 1 bit too far |
| `[31]` | hidden bit (dropped) |
| `[30:8]` | 23-bit mantissa |
| `[7]` | guard `g` |
| `[6:0]` | ORed into `sticky` (round + sticky bits together) |

If `exp_fix = 1`, `conv_i2f_fix` adds 1 back to the exponent. The mantissa slice doesn't need fixing: this only happens when `|a|` is a power of two, so every bit below the leading 1 is 0 and mant, g and sticky are all 0 either way.

### 2.6 Rounder (`conv_i2f_rounder`)

A dedicated rounder instead of the shared `fpu_rounder`, because I2F is much simpler: the result can never overflow, underflow or be subnormal.

| Mode | Round the magnitude up when |
|---|---|
| RNE | `g & (sticky \| mant[0])` (above half, or a tie with an odd LSB) |
| RTZ | never |
| RDN | negative and inexact |
| RUP | positive and inexact |
| RMM | `g` (≥ half an ULP, ties away from zero) |

- **Adding `round_up` to `{sa, exp, mant}` as one number.** A mantissa carry then flows into the exponent by itself, so no separate carry logic is needed.
- **No overflow is possible.** The largest exponent is 158 (2³¹), far below 255, so this needs no overflow check.
- **Zero** is forced to `+0`: the LZC of 0 gives a meaningless exponent, and `fcvt.s.w` of 0 is +0.
- `NX = g | sticky`: inexact whenever any bit was dropped. That only happens for magnitudes above 2²⁴.

---

## 3. Pipeline control

```
advance    = out_ready_i | ~valid_s2
in_ready_o = advance
busy_o     = valid_s1 | valid_s2
```

The whole pipeline moves together. When the output is stalled (`out_ready_i = 0` with a valid result), both stages hold and `in_ready_o` drops. Flush and reset clear both valid bits. Data registers aren't reset since they're only read when their valid bit is 1.

**Latency:** 2 cycles. **Throughput:** 1 per cycle.

---

## 4. F2I lane

### 4.1 What the spec requires

F2I is harder than I2F because the result **can** fall outside the destination range. A float can be ±∞, NaN, larger than 2³², or negative when the destination is unsigned. The RISC-V spec (Table 8.4) defines what to return in every one of those cases:

![RISC-V spec section 8.7, Table 8.4: valid input ranges for fcvt.int.s and the output for invalid inputs](images/fp_conv_table_spec.png)

Only the RV32 columns matter here (`FCVT.W.S`, `FCVT.WU.S`). Written out as the rules the hardware has to follow:

| Input | `fcvt.w.s` | `fcvt.wu.s` | Flags |
|---|---|---|---|
| rounded result in range | the rounded integer | the rounded integer | NX if any fraction was dropped |
| rounded result too large / +∞ | `0x7FFF_FFFF` (2³¹−1) | `0xFFFF_FFFF` (2³²−1) | NV only |
| rounded result too small / −∞ | `0x8000_0000` (−2³¹) | `0x0000_0000` | NV only |
| NaN (either sign) | `0x7FFF_FFFF` | `0xFFFF_FFFF` | NV only |

Two details from the table matter a lot for the design:

1. **The range is checked *after* rounding.** For `fcvt.wu.s`, −0.3 in RTZ rounds to 0, so it is a valid input (result 0 with only NX). −0.7 in RNE rounds to −1, so it is invalid (result 0 with NV). The same float can be valid or invalid depending on the rounding mode, so the final range check can't happen before the rounder.
2. **NaN ignores its sign.** A negative NaN still saturates high, not low.

When NV is raised, NX is **not** also raised. The result is "invalid", not "inexact". This matches the reference model (softfloat/Spike behaviour).

### 4.2 Datapath

```
                stage 1                                                      │ reg │                 stage 2                          │ reg │
                 ┌─► exp ───► f2i_shamt ──► shamt ──┐                        │     │                                                  │     │
operand ─► unpack┼─► mant ───────────────────────► f2i_rshift ─► int_a, g, sticky ─► f2i_round ─► int_rnd ─┐                           │     │
                 │                   shamt_neg ─┐                            │     │                       ▼                          │     │
                 └─► sign, class ─────────────► f2i_early ─► early_nv, sat_low ──────────────────► f2i_sat ─► result, NV, NX ─────────► │     │
```

The split follows the same idea as I2F: **stage 1 aligns** (unpack, shift amount, right shift, early checks) and **stage 2 rounds and checks the range** (one 33-bit adder, then the saturation mux).

### 4.3 Unpack (`fpu_unpack`)

The shared unpack module from the FMA is reused. It gives `sign`, the class bits, a 24-bit mantissa with the hidden bit attached, and a 10-bit **signed** unbiased-field exponent. Subnormals are pre-normalised inside it (the exponent goes below 1 and the mantissa is shifted until its MSB is 1). For F2I that doesn't change the result: every subnormal is far below 0.5, so it always ends up in the sticky bit. That's handled by the clamp in 4.4.

### 4.4 Shift amount (`conv_f2i_shamt`)

The value of the float is `1.m × 2^(exp − 127)`, so the leading 1 belongs at integer bit position `exp − 127`. The shifter (4.5) starts with the leading 1 on bit 31 and shifts it right by `shamt`, so it lands on bit `31 − shamt`. Setting the two equal:

```
31 − shamt = exp − 127
     shamt = 158 − exp          (158 = CONV_EXP_OFFSET, the same constant as I2F)
```

`diff = 158 − exp` is computed as a signed number and falls into three cases:

| `diff` | Meaning | Output |
|---|---|---|
| `< 0` | `exp > 158`, i.e. \|x\| ≥ 2³², too big for any 32-bit integer | `shamt_neg = 1` (the shifter output is ignored, so no clamp is needed) |
| `0 … 33` | normal case | `shamt = diff` |
| `> 33` | \|x\| < 0.25: every further shift gives the same result (`int = 0`, `g = 0`, `sticky = 1`) | clamp to `CONV_SHAMT_MAX = 33` |

**Why 33?** At `shamt = 32` the leading 1 lands exactly on the guard bit (values in [0.5, 1), which still matter for rounding). At 33 it's one bit below the guard, so `g = 0` and everything is in sticky. Any larger shift changes nothing, so 33 = `DATA_WIDTH + 1` is the smallest safe clamp. It keeps `shamt` at 6 bits (`CONV_SHAMT_WIDTH`) instead of 10.

`exp` for ±∞ / NaN (255) also gives `diff < 0`. That doesn't matter because `f2i_early` handles those from the class bits anyway.

### 4.5 Right shift (`conv_f2i_rshift`)

The mantissa is placed at the top of a 57-bit window and shifted right by `shamt`:

```
bit:   56 ............ 33 | 32 ...... 25 | 24 | 23 ............... 0
before:   mant (24 bits)   |  PAD_LOW = 8 |      BELOW = 25 zeros
           \_________ integer field (32) ________/
after  >> shamt:
       |<------------- int_a [56:25] ------------>| g  |<-- sticky (OR) -->|
```

- `PAD_LOW = 32 − 24 = 8`: zeros under the mantissa so its MSB starts on integer bit 31 (the `shamt = 0` case).
- `BELOW = CONV_SHAMT_MAX − PAD_LOW = 25`: the "catch zone" under the integer field. It's sized so that even at the maximum shift of 33 the mantissa's LSB still lands inside the window instead of falling off the bottom. Nothing is ever lost, so `sticky` is exact.
- `int_a = shifted[56:25]` (the integer magnitude, truncated), `g = shifted[24]` (the ½ bit), `sticky = |shifted[23:0]` (anything below ½).

Unlike I2F, the round and sticky bits are combined into `sticky` straight away. That's all the rounder needs to know: "exactly ½", "above ½" and "below ½".

**Example:** 2.5 = 1.01₂ × 2¹ has exp = 128, so `shamt = 30`. The mantissa `1010…0` shifts so that `int_a = 2`, `g = 1`, `sticky = 0`: the integer is 2, plus exactly one half.

### 4.6 Early invalid check (`conv_f2i_early`)

```
early_nv = is_inf | is_nan | shamt_neg
sat_low  = sign & ~is_nan
```

- `early_nv`: the input is already known to be invalid from stage 1 alone: ±∞, NaN, or |x| ≥ 2³² (too big for every destination, whatever the rounding).
- `sat_low`: which way to saturate. Negative inputs saturate low (`0x8000_0000` / `0`) and positive ones high. NaN always saturates high, so its sign bit is masked out. This bit is used for both early and late saturation.

Only these cases are caught early. Anything closer to the range edge (e.g. 2³¹ for signed, or −0.7 for unsigned) is left to the late check after rounding (4.8). Point 1 of 4.1 is why: the answer can depend on the rounding.

### 4.7 Pipeline register

Registered for stage 2: `f2i_sa`, `int_a`, `g`, `sticky`, `early_nv`, `sat_low`, `is_signed` (plus the shared `rnd_mode`, `tag` and `is_f2i`).

### 4.8 Round (`conv_f2i_round`)

**When to round the magnitude up.** This is the same idea as the I2F rounder, using the integer LSB as the "odd" bit:

| Mode | `round_up` |
|---|---|
| RNE | `g & (sticky \| int_a[0])` |
| RTZ | 0 |
| RDN | `sa & (g \| sticky)` (negative and inexact: away from zero is towards −∞) |
| RUP | `~sa & (g \| sticky)` (positive and inexact) |
| RMM | `g` |

**Rounding and negation in one adder.** A negative input needs `−(a + r)` as a two's-complement integer. Doing that literally takes two adders (`+r`, then `~x + 1`). Instead:

```
sa = 1:   −(a + r) = ~(a + r) + 1
                   = ~a − r + 1          (since ~x = −x − 1)
                   = ~a + (1 − r)
                   = ~a + ~r             (r is 1 bit: 1 − r = ~r)
sa = 0:            =  a + r
```

Both cases have the same shape: `(a XOR sa) + (r XOR sa)`. So the module is one 33-bit adder:

```
int_rnd = {sa, int_a ^ {32{sa}}} + (round_up ^ sa)
```

`int_rnd` is 33 bits: a signed result with `sa` as its sign extension. The extra bit lets stage 2 detect overflow without losing any information.

**Examples (RNE):**
- 2.5: `int_a = 2`, `g = 1`, `sticky = 0`, LSB even → `r = 0` → 2.
- −2.5: same fields, `sa = 1` → `{1, ~2} + ~0 = {1, 0xFFFF_FFFD} + 1 = 0xFFFF_FFFE` = −2.
- −0.0: `int_a = 0`, `r = 0` → `{1, 0xFFFF_FFFF} + 1` overflows the 33 bits to exactly `0`, so −0 converts to plain 0.

### 4.9 Late overflow and saturation (`conv_f2i_sat`)

`late_of` checks whether the rounded 33-bit value still fits the destination:

| Destination | Overflow when | Why |
|---|---|---|
| signed | `int_rnd[32] ^ int_rnd[31]` | a 33-bit signed number fits in 32 bits only if its top two bits are equal (bit 32 is just a sign extension of bit 31) |
| unsigned, positive | `int_rnd[32]` | the magnitude carried out past bit 31 |
| unsigned, negative | `int_rnd != 0` | the only negative input that is valid is one that rounds to 0 |

Then `is_sat = early_nv | late_of`, and the output is chosen:

| `is_sat` | `is_signed` | `sat_low` | `result` | flags |
|---|---|---|---|---|
| 0 | – | – | `int_rnd[31:0]` | NX = `g \| sticky` |
| 1 | 1 | 0 | `0x7FFF_FFFF` | NV |
| 1 | 1 | 1 | `0x8000_0000` | NV |
| 1 | 0 | 0 | `0xFFFF_FFFF` | NV |
| 1 | 0 | 1 | `0x0000_0000` | NV |

**Why the edges need the late check.** Some worked boundary cases:

| Input | Mode | `int_rnd` (33-bit) | Check | Result |
|---|---|---|---|---|
| +2³¹, `.w` | any | `0_8000_0000` | bits 32 ≠ 31 → overflow | `0x7FFF_FFFF`, NV |
| −2³¹, `.w` | any | `{1, 0x7FFF_FFFF} + 1 = 1_8000_0000` | bits equal → fits | `0x8000_0000`, no flags |
| −2³¹−256, `.w` | any | `1_7FFF_FF00` | bits differ → overflow | `0x8000_0000`, NV |
| 3.0×10⁹, `.wu` | RNE | `0_B2D0_5E00` | no carry out | `3000000000`, no flags |
| −0.3, `.wu` | RTZ | `0` | negative but zero → fits | `0`, NX |
| −0.7, `.wu` | RNE | rounds to −1 ≠ 0 | overflow | `0`, NV |

The +2³¹ and −2³¹ rows have the same exponent (158) and the same mantissa. Only the sign tells them apart, and only after the negation is it clear that −2³¹ fits. Checking the actual rounded value handles all of these with one rule per destination, so there are no extra special-case comparators in stage 1.

**Can rounding itself push a value out of range?** Not in single precision. Any float ≥ 2²³ is already an integer (`g = sticky = 0`), so `round_up` is 0 near the 2³¹ / 2³² edges. The late check is still written generally (a carry into bit 32 is handled), so the same logic would still be correct for a wider float format.

### 4.10 Output mux

```
result_s2 = is_f2i_s1 ? f2i_result            : i2f_result
status_s2 = is_f2i_s1 ? {f2i_nv, 3'b0, f2i_nx} : {4'b0, i2f_nx}
```

Conversions can only raise NV (F2I) and NX (both lanes). DZ, OF and UF are always 0.

---

## 5. Verification

Verilator + GoogleTest, `tests/tb/fpu/conv/conv_top_tb.cpp`.

```bash
cd tests/tb/fpu/conv && ./verify_conv_top.sh
```

### 5.1 Reference models

- **I2F:** the host's `(float)int32` / `(float)uint32` cast under `fesetround`, with NX read through `fetestexcept`, built with `-ffp-contract=off -frounding-math`. The host has no RMM mode, so RMM uses a hand-written reference model.
- **F2I:** written straight from Table 8.4. The float is widened to `double` (exact), rounded with `nearbyint` (RNE) / `trunc` (RTZ) / `floor` (RDN) / `ceil` (RUP) / `round` (RMM, ties away from zero). Then:
  - NaN → high saturation with NV
  - ±∞ → low/high saturation with NV
  - the rounded value is compared with the destination's min/max; out of range → saturate with NV
  - otherwise the integer, with NX if the rounded value ≠ the input

  Because the range check runs on the *rounded* value, the reference follows the "after rounding" rule from 4.1 independently of how the RTL does it.

### 5.2 Tests

| Test | Focus |
|---|---|
| `IdleAfterReset` | reset state: no output, not busy, ready |
| `LatencyIsTwoCycles` | 2-cycle latency for **both** lanes |
| `TagPassesThrough` | tag carried unchanged through both lanes |
| `InReadyLowWhenOutputStalled` | `in_ready_o` drops when the output is full and not taken; the held result doesn't change; the next result (an F2I behind an I2F) follows in order |
| `FlushClearsInFlight` | flush drops everything in the pipeline |
| `I2F_KnownValues` | hand-checked results: 0, ±1, 13, −2³¹, 2³²−1 (RNE vs RTZ), ties around 2²⁴ in RNE / RUP / RTZ / RMM |
| `I2F_DirectedAllModes` | 23 edge values × 5 modes × signed/unsigned |
| `I2F_PowersOfTwoAndNeighbours` | ±2ᵏ ± 3 for every k, which exercises the LZC off-by-one and the `exp_fix` path |
| `I2F_Random` | **100,000** random values (half shifted down for small magnitudes), random mode and signedness |
| `F2I_KnownValues` | hand-checked results: ties (2.5, 3.5, −2.5 in RNE vs RMM), every rounding direction, ±0, ±NaN, ±∞, signed/unsigned range edges (±2³¹, 2³², 3×10⁹, ±10²⁰), the "after rounding" cases (−0.3 / −0.7 into `.wu`), subnormals and tiny values in RUP / RDN |
| `F2I_ExponentSweep` | **every** exponent 0–255 × 12 mantissa patterns × both signs × 5 modes × signed/unsigned (61,440 cases). Covers every `shamt` including the clamp and the `shamt_neg` region. |
| `F2I_IntegerBoundaries` | ±4 ULPs around 2³¹−1, 2³¹, 2³²−1, 2³², −2³¹, −2³¹−1, 2²⁴, 2²⁴+1, ±0.5 in every mode and signedness |
| `F2I_Random` | **100,000** random floats, 3/4 of them with an exponent in 100–165 (so most hit the interesting range around 2⁻²⁷ … 2³⁸ instead of being trivially 0 or saturated) |
| `MixedStreamWithRandomBackpressure` | **10,000** I2F and F2I ops interleaved, with random input gaps and random `out_ready_i`: results in order, held while stalled, all received, not busy afterwards |

### 5.3 Results

**Milestone: I2F lane only.** Before F2I was added, the I2F lane was verified on its own (11 tests):

![conv_top I2F lane testbench passing](images/conv_i2f_done_top_verified.png)

**Final: both lanes.** After adding the F2I lane, the testbench was restructured (lane-prefixed test names; the zero cases were folded into the known-values tests, and the back-pressure stream now mixes both lanes). All 14 tests pass:

![conv_top testbench passing with both I2F and F2I lanes](images/verify_conv_top_f2i_incl_pass.png)

---

## 6. Next steps

- Possible optimisation: `fpu_unpack` normalises subnormals with a priority encoder and shifter. F2I doesn't need that, since every subnormal clamps to `shamt = 33` anyway. A lighter unpack (class bits + raw exponent) would shorten stage 1 if it turns out to be the critical path.
- **FPU top:** connect `conv_top` next to `fma_top`, `divsqrt_top` and `noncomp_top` behind the FPU dispatch and output arbiter. `F2I` results go to the **integer** regfile, so the core must set the regfile-select bit in `tag_i` for them.

---

[Next: stage 6, arbiter and FPU top →](../stage6_arbiter+top/README.md)
