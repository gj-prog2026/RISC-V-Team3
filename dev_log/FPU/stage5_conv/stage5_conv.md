# Stage 5: Conversion unit

The conversion unit handles `fcvt.s.w` / `fcvt.s.wu` (integer → float, **I2F**) and `fcvt.w.s` / `fcvt.wu.s` (float → integer, **F2I**). It is a **2-stage pipeline**: a result comes out 2 cycles after the handshake, and a new instruction can go in every cycle.

> **Status:** the I2F lane is done and verified. The F2I lane is not written yet; `conv_top` currently only has the I2F lane so it could be verified on its own first.

---

## 1. Interface

Same handshake as the other units (`in_valid_i` / `in_ready_o`, `out_valid_o` / `out_ready_i`, `flush_i`, `tag_i` / `tag_o`, `busy_o`, `status_o = {NV, DZ, OF, UF, NX}`). The differences:

| Port | Meaning |
|---|---|
| `operand_i` (32) | a single operand (rs1). Conversions only ever read one source, so there's no 3-element array. |
| `op_i` | `I2F` or `F2I` |
| `op_mod_i` | 0 = signed (`.w`), 1 = unsigned (`.wu`) |
| `rnd_mode_i` | real rounding mode, already resolved by the core |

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

_To be added._

---

## 5. Verification

Verilator + GoogleTest, `tests/tb/fpu/conv/conv_top_tb.cpp`. The reference is the host's `(float)int32` / `(float)uint32` cast under `fesetround`, with NX read through `fetestexcept`, built with `-ffp-contract=off -frounding-math`. The host has no RMM mode, so RMM uses a hand-written reference model.

| Test | Focus |
|---|---|
| `IdleAfterReset`, `LatencyIsTwoCycles` | reset state, 2-cycle latency |
| `KnownValues` | hand-checked results: 0, ±1, 13, −2³¹, 2³²−1 (RNE vs RTZ), ties around 2²⁴ in RNE / RUP / RTZ / RMM |
| `ZeroAllModes` | 0 gives +0 in every mode, signed and unsigned |
| `DirectedAllModes` | 23 edge values × 5 modes × signed/unsigned |
| `PowersOfTwoAndNeighbours` | ±2ᵏ ± 3 for every k, which exercises the LZC off-by-one and the `exp_fix` path |
| `Random` | **100,000** random values (half of them shifted down for small magnitudes), random mode and signedness |
| `TagPassesThrough` | tag is carried unchanged |
| `StreamWithRandomBackpressure` | **5,000** ops with random gaps on the input and random `out_ready_i`: results in order, held while stalled, all received |
| `InReadyLowWhenOutputStalled` | `in_ready_o` drops when the output is full and not taken |
| `FlushClearsInFlight` | flush drops everything in the pipeline |

```bash
cd tests/tb/fpu/conv && ./verify_conv_top.sh
```

### Results (I2F lane)

All 11 tests pass.

![conv_top I2F lane testbench passing](images/conv_i2f_done_top_verified.png)

---

## 6. Next steps

- Add the F2I lane (`fcvt.w.s` / `fcvt.wu.s`) and select between the lanes with `is_f2i` (already decoded and registered in stage 1, but not used yet).
- Extend the testbench with F2I cases: NaN / ±∞ / out-of-range inputs (NV and saturation), and rounding in every mode.
