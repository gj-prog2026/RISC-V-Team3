# Stage 3: Div/Sqrt unit

[← Previous: stage 2, FMA](../stage2_fma/README.md) · [FPU dev log index](../README.md)

The div/sqrt unit computes `fdiv.s` and `fsqrt.s`. Unlike the FMA, it is **multicycle and not pipelined**: it runs a loop that produces two result bits per clock and works on one instruction at a time. This page explains the algorithm, how each part of the unit works, and how it was verified.

The div/sqrt top is laid out like this:

![divsqrt top structure](images/divsqrt_top_structure.jpeg)

---

## 1. What the unit does

| Instruction | Computes | Algorithm |
|---|---|---|
| `fdiv.s`  | `a / b`   | radix-2 **non-restoring** division |
| `fsqrt.s` | `√a`      | radix-2 **restoring** square root |

Both use the same loop hardware, the same remainder register and the same rounder. One quotient bit comes out of each step, and two steps are chained in every clock cycle (`UNROLL = 2`).

**Why multicycle and not pipelined** (from the stage 1 plan): division and square root are a loop of 26 add/subtract steps. A fully pipelined unit would need 26 copies of the step hardware. Running the loop over 13 cycles needs only 2 copies, and each cycle only contains 2 adders, so the unit doesn't limit the clock speed. Division and square root are rare in real programs, so low throughput is acceptable.

---

## 2. Interface

The ports match the FMA's, so the FPU dispatch can treat every unit the same way.

| Port | Width | Dir | Meaning |
|---|---|---|---|
| `operands_i[3]` | 3 × 32 | in | `[0]` = rs1, `[1]` = rs2, `[2]` unused |
| `op_i` | 4 | in | `DIV` or `SQRT` |
| `op_mod_i` | 1 | in | unused (kept for a uniform interface) |
| `rnd_mode_i` | 3 | in | RNE / RTZ / RDN / RUP / RMM, already resolved by the core |
| `tag_i` | 6 | in | destination register + regfile select, carried through unchanged |
| `in_valid_i` / `in_ready_o` | 1 / 1 | in / out | input handshake. `in_ready_o` is 1 only in `IDLE`. |
| `out_valid_o` / `out_ready_i` | 1 / 1 | out / in | output handshake. The result is held until it is taken. |
| `flush_i` | 1 | in | drops the instruction in flight and returns to `IDLE` |
| `result_o` | 32 | out | rounded result |
| `status_o` | 5 | out | flags `{NV, DZ, OF, UF, NX}` |
| `tag_o` | 6 | out | tag of the instruction in `result_o` |
| `busy_o` | 1 | out | the unit is not in `IDLE` |

**Operands are only read in the handshake cycle.** Everything the loop needs later (remainder, divisor, exponent, sign, rounding mode, tag, `is_sqrt`) is copied into `loop_reg` on that edge. After that the core can change the inputs freely. The top-level testbench checks this by overwriting the inputs with junk right after the handshake.

---

## 3. Overview: FSM and datapath

```
              in_valid & ~special                  cnt == 1
   ┌──────┐ ─────────────────────► ┌──────┐ ─────────────────► ┌──────┐
   │ IDLE │                        │ ITER │ ◄─┐                │ POST │
   └──────┘ ◄──────┐               └──────┘   │ cnt > 1        └──────┘
      │            │                   └──────┘                    │
      │ in_valid   │ out_ready                                     │ always
      │ & special  │                ┌──────┐                       │
      └──────────────────────────►  │ DONE │ ◄─────────────────────┘
                   └──────────────  └──────┘
                     flush_i: any state → IDLE
```

| State | What happens | Outputs |
|---|---|---|
| `IDLE` | **PRE** runs combinationally on the inputs. On a handshake, either `loop_reg` loads the start values (normal case) or `out_reg` loads the special result straight away. | `in_ready_o = 1` |
| `ITER` | The two chained `divsqrt_step` copies run, and `loop_reg` takes their output. The counter goes 13 → 1. | `loop_iter = 1` |
| `POST` | `divsqrt_post` + `fpu_rounder` turn the final quotient and remainder into a packed result. `out_reg` captures it. | `out_load = 1` |
| `DONE` | The result is held until `out_ready_i`. | `out_valid_o = 1` |

```
            PRE (handshake cycle)                ITER (13 cycles)                 POST           DONE
 operands ─► decode ─► unpack a, b      ┌──────────────────────────────┐
             sign_logic                 │  loop_reg ─► step ─► step ─┐ │   loop_reg ─► post ─► rounder ─► out_reg ─► result_o
             pre_shift_sel ─► exp_unit ─┼─►  ▲                       │ │                                   ▲          status_o
             special_case ──────────────┼────┼───────────────────────┼─┼───────── special result ──────────┘          tag_o
                                        │    └───────────────────────┘ │      (skips the loop entirely)
                                        └──────────────────────────────┘
```

**Latency** (clock edges from the handshake to `out_valid_o`):

| Case | Latency | Breakdown |
|---|---|---|
| Normal div/sqrt | **15** | 1 (handshake → ITER) + 13 (ITER) + 1 (POST → DONE) |
| Special case (NaN, ∞, 0, x/0, √negative) | **1** | handshake → DONE |

`DONE` returns to `IDLE` on the edge where the result is taken, and only then is `in_ready_o` high again. So back-to-back normal operations start every 16 cycles.

**Flush.** `flush_i` overrides the next state, so the unit goes back to `IDLE` from any state. Whatever was in `loop_reg` / `out_reg` stays there but is never marked valid.

---

## 4. Stage by stage

### 4.1 PRE: decode, unpack, sign

- `divsqrt_decode`: `is_sqrt = (op_i == SQRT)`.
- `fpu_unpack` (shared with the FMA, in `rtl/fpu/common`): splits each operand into sign, a 10-bit signed exponent, a 24-bit mantissa and class bits. **Subnormals are pre-normalised**, so every mantissa is `1.xxx` from here on. This matters a lot: the loop can then assume the result's leading 1 is always in the same place (see 4.2).
- `divsqrt_sign_logic`: `sign = sa ^ sb` for division, and `0` for square root. The only square root with a non-zero sign bit is √(−0) = −0, and the special-case path handles it.

### 4.2 Pre-shift: keeping the quotient in [1, 2)

The loop always produces a quotient with its leading 1 at bit 25, weight 2⁰. So the quotient has to be in [1, 2). With that, the unit doesn't need a leading-zero counter or a normalising shifter after the loop. `divsqrt_pre_shift_sel` decides whether the operand needs to be doubled first:

| Op | Condition | Without pre-shift | With pre-shift |
|---|---|---|---|
| div | `m_a < m_b` | m_a / m_b ∈ [1, 2) | (2·m_a) / m_b ∈ [1, 2), exponent − 1 |
| sqrt | unbiased exponent is **odd** | √m_a ∈ [1, √2) | √(2·m_a) ∈ [√2, 2), exponent − 1 |

- **Division:** if m_a < m_b, then m_a / m_b is in (0.5, 1) and would have its leading 1 one place too low. Doubling m_a fixes that, and the exponent loses 1 to compensate.
- **Square root:** √(m × 2ᵉ) = √m × 2^(e/2), and e/2 must be a whole number. If e is odd, the unit writes x = (2·m) × 2^(e−1) instead, so the exponent becomes even. The parity check uses bit 0 of the unbiased exponent, which also works for negative (subnormal) exponents.

### 4.3 Exponent unit

`divsqrt_exp_unit` computes the result exponent (biased, signed 10-bit) before the loop starts:

```
div:   exp_base = ea − eb + 127 − pre_shift
sqrt:  exp_base = (ea − 127 − pre_shift) / 2 + 127
```

- **Division:** subtracting the exponents also cancels the bias, so 127 is added back.
- **Square root:** the bias is removed, the exponent is halved and the bias is added back. After the pre-shift `(ea − 127 − pre_shift)` is always even, so the `/ 2` is exact. SystemVerilog's signed division rounds toward zero, but that only matters for odd numbers, so it doesn't matter here.
- Example: √2.25 has ea = 128 (unbiased 1, odd), so pre_shift = 1 and exp_base = (128 − 127 − 1)/2 + 127 = 127. The result is 1.5 × 2⁰. ✓

`exp_base` can go below 1 (tiny quotient) or above 254 (overflow). POST and the rounder deal with both.

### 4.4 Special cases (decided in PRE)

`divsqrt_special_case` checks the class bits in the handshake cycle. If the result is fixed, the unit **skips the loop** and goes straight to `DONE`.

**Division**, in priority order:

| Priority | Condition | Result | Flag |
|---|---|---|---|
| 1 | either input is sNaN | canonical NaN | NV |
| 2 | either input is qNaN | canonical NaN | – |
| 3 | 0 / 0 | canonical NaN | NV |
| 4 | ∞ / ∞ | canonical NaN | NV |
| 5 | finite non-zero / 0 | ±∞ | **DZ** |
| 6 | x / ∞ | ±0 | – |
| 7 | 0 / x | ±0 | – |
| 8 | ∞ / x (including ∞ / 0) | ±∞ | – (∞ / 0 is **not** a divide-by-zero) |

**Square root** (operand b is ignored, so a junk b can never raise NV):

| Priority | Condition | Result | Flag |
|---|---|---|---|
| 1 | sNaN | canonical NaN | NV |
| 2 | qNaN (either sign) | canonical NaN | – |
| 3 | negative and not zero (including −∞) | canonical NaN | NV |
| 4 | ±0 | ±0 (√−0 = −0) | – |
| 5 | +∞ | +∞ | – |

The sNaN check comes before qNaN so that an sNaN always raises NV, even when the other input is a qNaN.

### 4.5 Start values and fixed-point format

The remainder and divisor are **29-bit two's-complement fixed point**:

```
  bit:   28  | 27  26  25 | 24 ....................... 0
        sign |  3 int bits |  25 fraction bits   (bit 25 = weight 2⁰)
```

- **25 fraction bits:** the last square-root trial value has weight 2⁻²⁵. Division alone would only need 24.
- **3 integer bits:** for division the remainder stays below 2·d < 4, so 2 bits would be enough. For square root, `2w` can get close to 8, so 3 bits are needed. Supporting square root decides the width.

The quotient register is **26 bits**: 24 mantissa bits + guard + round. Bit 25 has weight 2⁰. The sticky bit doesn't need a quotient bit, because it comes from the final remainder.

Start values (`divsqrt_top`, "option B": w₀ = pre-shifted operand / 2, the same rule for div and sqrt):

```
w0      = pre_shift ? {3'b000,  m_a, 2'b00}     // = m_a
                    : {4'b0000, m_a, 1'b0}      // = m_a / 2
divisor = {3'b000, m_b, 2'b00}                  // = m_b
quot    = 0
mask    = 1 << 25                               // one-hot: the next bit decided
```

Every step starts by doubling `w`, so the first step works on the full pre-shifted operand and the first quotient bit has weight 2⁰.

### 4.6 The step (`divsqrt_step`)

Each step makes one quotient bit. Two copies are chained combinationally inside `divsqrt_top` with a `generate` loop (`rem_chain[0] → [1] → [2]`). `loop_reg` feeds `[0]` and takes `[2]` back on each `ITER` edge.

```
double_rem = w << 1
operand    = is_sqrt ? T : d                 // T = 2Q + 2^−i  =  {2'b00, Q, 1'b0} | {3'b000, mask}
subtract   = is_sqrt | (w ≥ 0)
sum        = double_rem ± operand            // one adder: operand XOR {subtract}, + subtract
q_bit      = (sum ≥ 0)
Q         |= q_bit ? mask : 0                // write the bit at the mask position
mask     >>= 1
```

**Division: non-restoring.** If the remainder is ≥ 0 the step subtracts d, otherwise it adds d. The new remainder is **always** kept, even when it is negative. This avoids a restoring divider's "undo the subtract" mux, so every step is just one add/subtract. The quotient bit is 1 when the new remainder is ≥ 0. Choosing the next operation from the sign of the remainder makes those {0, 1} bits the correct binary quotient directly, so no conversion is needed at the end.

**Worked example, 1.5 / 1.25 = 1.2 = 1.0011 0011…₂.** m_a ≥ m_b, so there is no pre-shift and w₀ = 0.75:

| Step | 2w | w ≥ 0? | Operation | New w | q bit |
|---|---|---|---|---|---|
| 0 | 1.5 | yes | − 1.25 | 0.25 | 1 |
| 1 | 0.5 | yes | − 1.25 | −0.75 | 0 |
| 2 | −1.5 | no | + 1.25 | −0.25 | 0 |
| 3 | −0.5 | no | + 1.25 | 0.75 | 1 |
| 4 | 1.5 | yes | − 1.25 | 0.25 | 1 |

That gives Q = 1.0011…, and then the pattern repeats.

**Square root: restoring.** Each step tries the next bit: "does (Q + 2⁻ⁱ)² still fit under x?". In residual form that becomes `2w − (2Q + 2⁻ⁱ) ≥ 0`, so the trial value is T = 2Q + 2⁻ⁱ. In hardware it costs no adder: Q shifted left by one, with the mask bit ORed in. If the trial fails, the step keeps `2w`, so the square-root remainder is never negative.

- **Why restoring for sqrt:** with non-restoring, a negative residual would need an add-back with a different trial value (2Q − 2⁻ⁱ). Restoring only needs one mux on the remainder and keeps the step simple.
- **Why the mask:** square root needs to know the *position* of the bit being decided in order to build T. The same one-hot mask also writes the quotient bit in place, which gives the same result as shifting bits in.

**Worked example, √2.25 = 1.5.** The exponent is odd, so x = 2 × 1.125 = 2.25 and w₀ = 1.125:

| Step | 2w | T = 2Q + 2⁻ⁱ | 2w − T | Fits? | Q |
|---|---|---|---|---|---|
| 0 | 2.25 | 1 | 1.25 | yes | 1 |
| 1 | 2.5 | 2.5 | 0 | yes | 1.1 |
| 2 | 0 | 3.25 | < 0 | no, keep 0 | 1.10 |
| … | 0 | … | < 0 | no | 1.1000… |

The remainder ends at 0, so the result is exact (no sticky) and √2.25 = 1.1₂ = 1.5. ✓

### 4.7 POST (`divsqrt_post`)

POST reads the final values in `loop_reg` and produces what the rounder needs:

1. **Remainder correction (division only).** A non-restoring remainder may end up negative. In that case `corr_rem = w + d` gives the true remainder. Square-root remainders are never negative, so nothing changes for them.
2. **Sticky.** `sticky = (corr_rem != 0)`. A non-zero remainder means the true result has more 1s below the round bit.
3. **Subnormal results.** If `exp_base < 1` the result is tiny. The quotient is shifted right by `1 − exp_base` and the exponent is set to 1, the same convention the FMA uses. The shift works on `{quotient, 26'b0}` (52 bits), so bits that leave the round position are collected into sticky and not lost.
4. **Clamp.** If the shift is 26 or more, every quotient bit falls below the round bit. The output is then mant = g = r = 0 and s = |quotient | sticky.
5. **Slicing:** the top 24 bits become the mantissa, then g, r, and the OR of everything below goes into s.

Square-root results are never tiny (even √(smallest subnormal) ≈ 2⁻⁷⁴·⁵ is a normal number), so only division uses steps 3 and 4.

### 4.8 Rounder and output

`fpu_rounder` (shared with the FMA) applies the rounding mode and handles mantissa carry, overflow by mode, subnormal packing and the OF / UF / NX flags. See the stage 2 log, section 5.10. `result_zero` is tied to 0 because a quotient that didn't take the special-case path is never exactly zero. It can still *round* to zero when it underflows, and the rounder handles that through the mantissa.

`out_reg` is loaded in two cases:

| When | Takes |
|---|---|
| handshake with `is_special` | `special_result`, status `{NV, DZ, 000}`, `tag_i` |
| `POST` | rounded result, status `{00, OF, UF, NX}`, `tag_L` |

---

## 5. Parameters (`fpu_pkg.sv`)

| Parameter | Value | Where it comes from |
|---|---|---|
| `DIVSQRT_WIDTH` | 29 | `FULL_MANT_WIDTH + 5` = sign + 3 integer bits + 25 fraction bits |
| `QUOT_WIDTH` | 26 | `FULL_MANT_WIDTH + 2` = 24 mantissa bits + g + r |
| `DIVSQRT_ITERS` | 26 | one quotient bit per step |
| `UNROLL` (`divsqrt_top` parameter) | 2 | steps chained per cycle; must divide 26 |
| `ITER_CYC` (`divsqrt_fsm`) | 13 | `DIVSQRT_ITERS / UNROLL` |
| `CNT_WIDTH` (`divsqrt_fsm`) | 4 | `$clog2(ITER_CYC + 1)` |

`UNROLL` trades area and cycle time against latency. `UNROLL = 1` gives 26 ITER cycles with one adder per cycle, and `UNROLL = 13` gives 2 ITER cycles with 13 adders in series. 2 keeps the critical path short (two 29-bit adders) while halving the loop time.

---

## 6. File map

| File | Role |
|---|---|
| `rtl/fpu/common/fpu_pkg.sv` | widths (incl. `DIVSQRT_WIDTH`, `QUOT_WIDTH`, `DIVSQRT_ITERS`), op enum, canonical NaN |
| `rtl/fpu/common/fpu_unpack.sv` | field split, classification, subnormal pre-normalisation (shared with the FMA) |
| `rtl/fpu/common/fpu_rounder.sv` | rounding, packing, OF/UF/NX (shared with the FMA) |
| `divsqrt/divsqrt_decode.sv` | `op_i` → `is_sqrt` |
| `divsqrt/divsqrt_sign_logic.sv` | result sign (`sa ^ sb`, or 0 for sqrt) |
| `divsqrt/divsqrt_pre_shift_sel.sv` | `m_a < m_b` (div) or odd exponent (sqrt) |
| `divsqrt/divsqrt_exp_unit.sv` | result exponent before the loop |
| `divsqrt/divsqrt_special_case.sv` | NaN / ∞ / 0 / x÷0 / √negative results, NV and DZ |
| `divsqrt/divsqrt_step.sv` | one non-restoring div / restoring sqrt step |
| `divsqrt/divsqrt_loop_reg.sv` | remainder, divisor, quotient, mask + side signals across ITER/POST |
| `divsqrt/divsqrt_post.sv` | remainder correction, sticky, subnormal shift, clamp, slicing |
| `divsqrt/divsqrt_out_reg.sv` | holds result / status / tag through DONE |
| `divsqrt/divsqrt_fsm.sv` | IDLE / ITER / POST / DONE, counter, handshake, flush, busy |
| `divsqrt/divsqrt_top.sv` | wires PRE, the chained steps, POST and the registers together |

---

## 7. Verification

Every testbench uses **Verilator + GoogleTest**. The building blocks are tested on their own against C++ reference models, and `divsqrt_top` is tested as a whole against the host CPU's `a / b` and `sqrtf`. The host is IEEE-754 correct, so results and flags (read with `fetestexcept`) can be compared bit for bit. The top-level build uses `-ffp-contract=off -frounding-math` so the compiler can't fold or reorder the reference operations.

| Testbench | Tests | Focus |
|---|---|---|
| `divsqrt_special_case_tb` | 27 | every division and square-root special case, NaN priority (sNaN vs qNaN, NaN beats 0 and ∞), ∞ / 0 without DZ, √−0 = −0, junk operand b ignored for sqrt |
| `divsqrt_step_tb` | 6 | division worked example, exact cases, **100,000 random** 26-step divisions against `floor(x/d · 2²⁵)` plus a sticky check. Square root: the first two bits, exact squares, **100,000 random** 26-step square roots against an integer `isqrt`. Also checks the sqrt remainder never goes negative and the divisor input is ignored for sqrt. |
| `divsqrt_post_tb` | 8 | normal walkthrough, exact (no sticky), negative remainder corrected to 0 or to sticky, exponent boundaries 127 … −150, shift by 3, clamp, **50,000 random** cases |
| `divsqrt_top_tb` | 16 | latency (15 normal, 1 special), busy / not ready while working, holding the result until `out_ready_i`, flush during ITER, div basics / specials / overflow in all modes / subnormal results and inputs, sqrt basics / specials / subnormal inputs, **3 × 20,000 random** cases (fully random div, div with close exponents to exercise the pre-shift, positive finite sqrt) across RNE/RTZ/RDN/RUP |

**Build and run** (each module has its own script):

```bash
cd tests/tb/fpu/divsqrt && ./verify_divsqrt_top.sh     # or ./verify_divsqrt_<module>.sh
```

### Results

**special_case**

![divsqrt_special_case testbench passing](images/divsqrt_verify_special_case_pass.png)

**step**: first version (division only, 3 tests)

![divsqrt_step testbench passing, division only](images/divsqrt_verify_step_pass.png)

**step**: final version, with square root added (6 tests)

![divsqrt_step testbench passing, with sqrt](images/divsqrt_verify_step_with_sqrt_pass.png)

**post**

![divsqrt_post testbench passing](images/divsqrt_verify_post_pass.png)

**divsqrt_top** (full unit). The first screenshot shows the top of the run, including `LatencyNormal` and `LatencySpecialIsOneCycle`.

![divsqrt_top testbench, start of the run](images/divsqrt_verify_divsqrt_top_pass.png)

The second shows the end of the run: all 16 tests pass.

![divsqrt_top testbench passing](images/divsqrt_verify_top_pass2.png)

---

## 8. Next steps

- **RMM is not covered at the top level.** The host has no round-to-nearest-max-magnitude mode, so the random tests only use RNE/RTZ/RDN/RUP. RMM goes through the same `fpu_rounder` that was tested with RMM in stage 2, but a few directed RMM tie cases for div/sqrt would close the gap.
- **FPU top:** connect `divsqrt_top` next to `fma_top` behind the FPU dispatch and the round-robin output arbiter from the stage 1 plan. Because `in_ready_o` is low for ~16 cycles, the dispatch has to stall only div/sqrt instructions while FMA instructions keep issuing. As with the MDU, results can then finish out of order, so the core must use `tag_o`.

---

[Next: stage 4, noncomp →](../stage4_noncomp/README.md)
