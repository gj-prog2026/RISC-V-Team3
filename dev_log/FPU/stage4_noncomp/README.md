# Stage 4: Non-computational unit

The non-computational ("noncomp") unit handles the FP instructions that aren't arithmetic: sign injection, min/max, compare and classify. None of them need rounding, normalising or a loop. They only look at the sign bit, the class of each operand and an integer compare of the bit patterns. So the whole unit is **combinational logic followed by a single output register**: a result is ready one cycle after the handshake, and the unit can take a new instruction every cycle.

The output register was there in order to break a long chain of combinational logic, taking into account the result need to go through arbiter as well.

This page explains what each instruction has to do, how each block works, why it was designed that way, and how the unit was verified.

---

## 1. What the unit does

| `op_i` | funct3 (on `rnd_mode_i`) | Instruction | Result | Goes to |
|---|---|---|---|---|
| `SGNJ` | `000` / `001` / `010` | `fsgnj.s` / `fsgnjn.s` / `fsgnjx.s` | rs1 with a new sign bit | FP regfile |
| `MINMAX` | `000` / `001` | `fmin.s` / `fmax.s` | the smaller / larger operand | FP regfile |
| `CMP` | `000` / `001` / `010` | `fle.s` / `flt.s` / `feq.s` | 0 or 1 | int regfile |
| `CLASSIFY` | `001` | `fclass.s` | 10-bit one-hot mask | int regfile |

The only exception flag these instructions can raise is **NV** (invalid). DZ, OF, UF and NX can never happen, so `status_o` is always `{nv, 4'b0}`.

**Why a separate single-cycle unit** (from the stage 1 plan): these operations are short. Putting them through the 5-stage FMA pipeline or the multicycle div/sqrt loop would only add latency. A small unit of its own keeps them at 1 cycle and leaves the FMA and div/sqrt free for real arithmetic.

---

## 2. Interface

The ports follow the same pattern as the FMA and div/sqrt units, so the FPU dispatch and output arbiter can treat all units the same way.

| Port | Width | Dir | Meaning |
|---|---|---|---|
| `operands_i[3]` | 3 × 32 | in | `[0]` = rs1, `[1]` = rs2, `[2]` unused. Kept as a 3-element array so it matches the FMA port. |
| `op_i` | 4 | in | `SGNJ`, `MINMAX`, `CMP` or `CLASSIFY` |
| `rnd_mode_i` | 3 | in | not a rounding mode here: it carries the instruction's **funct3** (see 3.1) |
| `tag_i` | 6 | in | destination register + regfile select, carried through unchanged |
| `in_valid_i` / `in_ready_o` | 1 / 1 | in / out | input handshake |
| `out_valid_o` / `out_ready_i` | 1 / 1 | out / in | output handshake. The result is held until it is taken. |
| `flush_i` | 1 | in | drops the result in the output register |
| `result_o` | 32 | out | result (FP value, or integer for `CMP` / `CLASSIFY`) |
| `status_o` | 5 | out | flags `{NV, DZ, OF, UF, NX}`; only NV can be 1 |
| `tag_o` | 6 | out | tag of the instruction in `result_o` |
| `busy_o` | 1 | out | the output register holds a result that hasn't been taken yet |

Unlike the other two units, `noncomp_top` has **no `op_mod_i` port**: none of the four operations has a variant that needs it. (The conversions planned for this unit will need one, see section 7.)

---

## 3. Overview

```
 operands_i[0] = a ─┬─► fpu_unpack ─► sa, class_a ─┬──────────────────────────► classify ──────► class_result ─┐
 operands_i[1] = b ─┼─► fpu_unpack ─► sb, class_b ─┤                                                          │
                    │                              ├─► any_nan, any_snan, both_zero                           │
                    │                              │                                                          ▼
                    │                              └─► sign_logic ─► {sign_eff, a[30:0]} ─► sgnj_result ─► resultmux ─► out_reg ─► result_o
                    │                                                                                         ▲   ▲       status_o
                    └─► mag_cmp (a[30:0], b[30:0]) ─► mag_lt, mag_eq ─► lt_eq ─► lt, eq ─┬─► cmp ───────────┘   │       tag_o
                                                                                         └─► minmax ────────────┘
 op_i, rnd_mode_i ─► decode ─► op_sel, funct3 ────────────────────────────────────────────────────────────────┘
```

All four results are computed in parallel every cycle, and `noncomp_resultmux` picks one with `op_sel`. Every block is small, so computing all of them and choosing one at the end is simpler (and faster) than enabling only the block that's needed.

**Latency:** 1 clock edge from the handshake to `out_valid_o`. **Throughput:** 1 instruction per cycle, as long as the arbiter keeps `out_ready_i` high.

---

## 4. Block by block

### 4.1 Decode (`noncomp_decode`)

- `op_i` is mapped to a 2-bit `op_sel` (`NC_SGNJ`, `NC_MINMAX`, `NC_CMP`, `NC_CLASS`, defined in `fpu_pkg`).
- **funct3 comes in on `rnd_mode_i`.** For these instructions, bits [14:12] of the encoding hold funct3 (J / JN / JX, MIN / MAX, LE / LT / EQ) and not a rounding mode (see the encoding diagram in 4.2). The core already sends those bits to the FPU as `rnd_mode_i`, so the unit reuses that port. There's no need for an extra port.
- **Default is `NC_SGNJ`.** If an unexpected `op_i` ever arrives, sign injection is the safest choice because it never raises any flags, so a bad decode can't corrupt `fflags`.

### 4.2 Sign injection (`noncomp_sign_logic`)

![RISC-V spec v2.2: sign-injection instructions](images/manual_logic_for_result_sign_in_fsgnj_variants.png)

The result keeps every bit of rs1 except the sign bit, and the sign comes from this table (taken directly from the RISC-V v2.2 spec text above):

| funct3 | Instruction | Result sign |
|---|---|---|
| `00` | `fsgnj.s`  | `sb` |
| `01` | `fsgnjn.s` | `~sb` |
| `10` | `fsgnjx.s` | `sa ^ sb` |

`noncomp_top` then builds `sgnj_result = {sign_eff, a[30:0]}`.

- **Only 2 bits of funct3 are needed.** The decode block passes 3 bits, but the valid values are 0 to 2, so `sign_logic` takes `funct3[1:0]`.
- **The raw bits of `a` are used, not the unpacked mantissa.** Sign injection must not change the rest of the number. In particular it must **not canonicalise NaNs** (see the spec text in 4.4): `fneg.s` of an sNaN must give the same sNaN with the sign flipped. Taking `a[30:0]` straight from the input keeps the NaN payload exactly.
- **No flags.** Sign injection is a bit operation, so it never raises NV, even with an sNaN input.
- The pseudo-instructions come for free: `fmv.s rx, ry` = `fsgnj.s rx, ry, ry`, `fneg.s` = `fsgnjn.s`, `fabs.s` = `fsgnjx.s` (because `s ^ s = 0`).

### 4.3 Magnitude compare and less-than / equal

Compare and min/max both need to know whether a < b and whether a == b. Those two signals are shared by both blocks.

**Step 1: compare magnitudes (`noncomp_mag_cmp`).**
FP numbers are stored in **sign-magnitude** form, and bits [30:0] (exponent, then mantissa) are ordered so that a bigger bit pattern is always a bigger magnitude:

- the biased exponent is unsigned and sits above the mantissa, so a larger exponent always wins;
- within one exponent, a larger mantissa wins;
- subnormals have exponent 0, so they're automatically smaller than every normal number, and +0/−0 have magnitude 0, the smallest.

So `|a| < |b|` is just an **unsigned integer compare** of `a[30:0]` and `b[30:0]`. There's no need to unpack, convert to two's complement or align anything. The ports are 31 bits wide (`DATA_WIDTH-2:0`), and `noncomp_top` slices the sign off when it connects them.

**Step 2: add the signs (`noncomp_lt_eq`).**

```
eq = (sa & sb & mag_eq) | (~sa & ~sb & mag_eq) | both_zero
lt = (mag_lt & ~sa & ~sb)              // 1. both positive: smaller magnitude is smaller
   | (~mag_lt & sa & sb & ~eq)         // 2. both negative: LARGER magnitude is smaller
   | (sa & ~sb & ~both_zero)           // 3. a negative, b positive
```

- **eq:** same sign and same magnitude, or both are zero. The spec treats −0 and +0 as **equal**, but their bit patterns differ, so `both_zero` has to be added as its own term.
- **lt case 2:** with both negative, a < b when |a| > |b|. `mag_lt` only gives `<`, so `~mag_lt` means `>=`. The `~eq` removes the equal case so only `>` is left.
- **lt case 3:** a negative and b positive normally means a < b, **except** for −0 vs +0, which are equal. So `both_zero` is removed.
- NaNs are not handled here. `lt` and `eq` are meaningless when either input is NaN, and the `cmp` and `minmax` blocks check for NaN before using them.

### 4.4 Min / max (`noncomp_minmax`)

![RISC-V spec v2.2: FMIN/FMAX NaN rules and sign-injection NaN rule](images/manual_logic_for_fmin_sign_inj_NaN_case.png)

The NaN rules are taken from the RISC-V v2.2 spec (above), which follows IEEE 754-2008:

| Priority | Condition | Result | NV |
|---|---|---|---|
| 1 | at least one sNaN, **or** both qNaN | canonical NaN (`0x7FC00000`) | 1 if any sNaN |
| 2 | only a is qNaN | b | 0 |
| 3 | only b is qNaN | a | 0 |
| 4 | otherwise | min or max of a and b | 0 |

For the normal case there's one helper signal:

```
pick_a = lt | (both_zero & a[31])       // "return a" for fmin
fmin:  pick_a  ? a : b
fmax:  ~pick_a ? a : b
```

- **Signed zeros.** `lt` says −0 and +0 are equal, but for min/max the spec orders **−0 < +0**: `fmin(−0, +0) = −0` and `fmax(−0, +0) = +0`. The `both_zero & a[31]` term covers this. If a is −0, a is the minimum. If a is +0, b is either −0 (the minimum) or +0 (same value), so picking b is correct both ways.
- **fmax reuses `pick_a`** instead of having its own "a > b" signal. When `pick_a = 0`, a ≥ b, so a is the maximum. If a == b (non-zero), both have the same bits, so it doesn't matter which one is returned.
- **`is_max = funct3[0]`:** `000` is min and `001` is max, so only bit 0 is needed.
- **NV is raised for any sNaN**, even when the result is a number. That's why `nv = any_snan` is set at the top, before the result is chosen.

### 4.5 Compare (`noncomp_cmp`)

| funct3 | Instruction | Result is 1 when | NV when |
|---|---|---|---|
| `00` | `fle.s` | `(lt \| eq)` and no NaN | **any** NaN |
| `01` | `flt.s` | `lt` and no NaN | **any** NaN |
| `10` | `feq.s` | `eq` and no NaN | **sNaN** only |

- **Any NaN makes the result 0.** A NaN is unordered: it isn't less than, equal to or greater than anything, not even itself.
- **Different NV rules.** IEEE 754 says `flt` and `fle` are *signaling* comparisons (an ordering of a NaN is meaningless, so even a qNaN raises NV), while `feq` is a *quiet* comparison (asking "is this equal?" is a valid question for a qNaN, so only an sNaN raises NV). That's why `nv = any_nan` is the default and the `feq` case overrides it with `nv = any_snan`.
- **Outputs are set at the top of `always_comb`.** `nv` and `cmp_result` get default values before the `case`, so every path assigns them. Otherwise a path that doesn't assign them would infer a latch and hold the previous value.
- The result is a **32-bit integer** (0 or 1) because it's written to the integer regfile.

### 4.6 Classify (`noncomp_classify`)

![IEEE 754-2019: the floating-point data that can be represented](images/IEEE754_2019_fp_def.png)

IEEE 754 defines exactly the kinds of data a float can hold (above): signed zeros and non-zero numbers (normal or subnormal), two infinities, and two NaNs (qNaN and sNaN). With the sign, that gives exactly **10 classes**, and `fclass.s` returns a one-hot mask with one bit per class:

| Bit | Class | Bit | Class |
|---|---|---|---|
| 0 | −∞ | 5 | +subnormal |
| 1 | −normal | 6 | +normal |
| 2 | −subnormal | 7 | +∞ |
| 3 | −0 | 8 | sNaN |
| 4 | +0 | 9 | qNaN |

- **Always 10 bits**, for RV32 and RV64 alike. `noncomp_top` zero-extends the mask to 32 bits (`DATA_WIDTH'(mask)`) before it goes to the integer regfile.
- **The class bits come from the shared `fpu_unpack`** (in `rtl/fpu/common`), the same module the FMA and div/sqrt use. So all three units agree on what counts as a subnormal or a NaN. The unpack's `mant` and `exp` outputs are left open because nothing here needs them; synthesis removes the unused logic.
- **NaNs ignore the sign.** Bits 8 and 9 don't have a + and − version, so the sign isn't checked for them.
- The classes are mutually exclusive, so the `if / else if` chain always sets exactly one bit. `mask = '0` at the top again avoids a latch.

### 4.7 Result mux (`noncomp_resultmux`)

`op_sel` picks the result and the matching NV:

| `op_sel` | Result | NV |
|---|---|---|
| `NC_SGNJ` | `sgnj_result` | 0 |
| `NC_MINMAX` | `minmax_result` | `minmax_nv` |
| `NC_CMP` | `cmp_result` | `cmp_nv` |
| `NC_CLASS` | `class_result` | 0 |

`nv = 0` is set before the `case`, so sign injection and classify can never raise a flag, even though the min/max and compare blocks are always computing in the background.

### 4.8 Output register (`noncomp_out_reg`)

The datapath before this point is fully combinational: unpack → 31-bit magnitude compare → lt/eq → min/max → result mux. Sending that straight into the FPU output arbiter and the writeback path would make **one long combinational path**. So a register was added at the output to break it, at the cost of 1 cycle of latency.

```
in_ready_o = ~valid_q | out_ready_i      // empty, or the held result leaves this cycle
load       = in_valid_i & in_ready_o
```

- **Back-to-back without bubbles.** `in_ready_o` is also high when the register is full but its result is being taken in the same cycle. So with `out_ready_i` high the unit takes one instruction and outputs one result every cycle.
- **Holds when the arbiter says no.** If `out_ready_i = 0` while a result is held, `in_ready_o` drops and the core stalls the next noncomp instruction. The result, status and tag stay unchanged until they're taken.
- **Only the valid bit is reset.** `result_o`, `status_o` and `tag_o` are only read while `valid_q = 1`, so they don't need a reset. That keeps the reset network smaller, and those registers are put at the top of the `always_ff`.
- **Flush** clears `valid_q`, so the result is dropped and the unit is immediately ready again.
- `busy_o = valid_q`: the unit is busy only while it holds a result that hasn't been written back.

---

## 5. File map

| File | Role |
|---|---|
| `rtl/fpu/common/fpu_pkg.sv` | `fpu_op` enum (`SGNJ` … `CLASSIFY`), `noncomp_sel_e`, `fp_class_t`, `CANON_NAN` |
| `rtl/fpu/common/fpu_unpack.sv` | sign and class bits (shared with the FMA and div/sqrt) |
| `noncomp/noncomp_decode.sv` | `op_i` → `op_sel`, `rnd_mode_i` → funct3 |
| `noncomp/noncomp_sign_logic.sv` | result sign for `fsgnj` / `fsgnjn` / `fsgnjx` |
| `noncomp/noncomp_mag_cmp.sv` | unsigned compare of `a[30:0]` and `b[30:0]` |
| `noncomp/noncomp_lt_eq.sv` | signed `lt` / `eq` with −0 == +0 |
| `noncomp/noncomp_cmp.sv` | `fle` / `flt` / `feq` results and NV |
| `noncomp/noncomp_minmax.sv` | `fmin` / `fmax` with NaN and signed-zero rules |
| `noncomp/noncomp_classify.sv` | 10-bit one-hot `fclass` mask |
| `noncomp/noncomp_resultmux.sv` | picks the result and NV for `op_sel` |
| `noncomp/noncomp_out_reg.sv` | output register and handshake |
| `noncomp/noncomp_top.sv` | wires everything together |

---

## 6. Verification

The unit is tested as a whole with **Verilator + GoogleTest** (`tests/tb/fpu/noncomp/noncomp_top_tb.cpp`). Each block is only a few lines of logic, so one top-level testbench with a full reference model covers every block and the handshake too.

**Reference model.** A C++ model written from the RISC-V v2.2 spec (which follows IEEE 754-2008). Compare uses the host's float `<`, `<=`, `==`, which already give `false` for NaN and treat −0 == +0. Classify uses `std::fpclassify`. Min/max and sign injection are written out by hand, because the host's `fminf` / `fmaxf` don't follow the v2.2 sNaN rule and don't order −0 < +0.

**How each instruction is run.** `run()` does one handshake, then **scrambles the inputs with random values** right after the clock edge and checks that `out_valid_o` is high and `result_o` / `tag_o` are still right. That proves the result is really held in the output register and doesn't depend on the inputs any more. rs3 is always driven with junk to check that it's ignored.

| Test | Focus |
|---|---|
| `SgnjPseudoInstructions` | `fmv.s`, `fneg.s`, `fabs.s` |
| `SgnjKeepsNaNPayloadNoFlags` | `fsgnjn` of an sNaN keeps the payload, flips only the sign, raises no NV |
| `CmpDirected` | positive/negative orderings (−3 vs −5), equal values with `flt` vs `fle`, −0 < +0 is false, −0 == +0, a carry across the exponent/mantissa boundary (`0x3FFFFFFF` < 2.0), largest subnormal < smallest normal |
| `CmpNaNFlags` | `feq` quiet with qNaN and NV with sNaN; `flt` / `fle` NV with any NaN; result always 0 |
| `MinMaxSignedZero` | all four orderings of ±0 for `fmin` and `fmax` |
| `MinMaxNaN` | one qNaN returns the other operand; two qNaNs and any sNaN give the canonical NaN; NV only for sNaN |
| `MinMaxNegatives` | `fmin(−3, −5) = −5`, `fmax(−3, −5) = −3` |
| `ClassifyEveryClass` | all 10 classes, including sNaN/qNaN of both signs and the boundary values, with a random rs2 |
| `RandomAllOps` | **50,000 random** instructions across all 9 funct3 variants. Each operand is a random 32-bit pattern half the time and a special value (±0, ±∞, NaNs, sub/normal boundaries, …) the other half, so special cases come up often. Result and status are both checked against the model. |
| `ClassifyOneHotRandom` | **20,000 random** inputs: the mask always has exactly one bit set |
| `HoldsResultWhenNotAccepted` | with `out_ready_i = 0` the result and tag are held and `in_ready_o` drops; when `out_ready_i` returns, the next op is taken in the same cycle |
| `BackToBack` | one op per cycle with `out_ready_i` high: one result per cycle, no bubbles, tags in order |
| `FlushDropsResult` | flush clears `out_valid_o` and `busy_o` and the unit is ready again |
| `IdleAfterReset` | not valid, not busy, ready |

**Build and run:**

```bash
cd tests/tb/fpu/noncomp && ./verify_noncomp_top.sh
```

### Results

All 14 tests pass.

![noncomp_top testbench passing](images/noncomp_top_verify_pass.png)

---

## 7. Next steps

- **Conversions (`F2I` / `I2F`) are not in this unit yet.** The stage 1 plan puts `fcvt.w[u].s` and `fcvt.s.w[u]` here as well, and `fpu_op` already has `F2I` / `I2F`. Unlike the four ops above, they need rounding (through the shared `fpu_rounder`), raise NX/NV, and need an `op_mod_i` port for the signed/unsigned variants.
- **`fmv.x.w` / `fmv.w.x`** (moving raw bits between the int and FP regfiles) aren't handled yet. `fmv.x.w` shares its opcode and funct5 with `fclass.s` (funct3 `000` vs `001`), so the decode has to tell them apart. They could also be done in the core without going through the FPU at all.
- **Spec version for `fmin` / `fmax`.** This unit follows RISC-V v2.2 / IEEE 754-2008: any sNaN input gives the canonical NaN. The later ratified F extension (v2.2 in the 2019 unprivileged spec) switched to IEEE 754-2019 `minimumNumber` / `maximumNumber`, where an sNaN with a number returns the **number** (NV is still raised). It's a one-line change in `noncomp_minmax` (drop the `| nv` from the canonical-NaN condition) plus the matching line in the reference model, if the team decides to follow the newer spec.
- **FPU top:** connect `noncomp_top` next to `fma_top` and `divsqrt_top` behind the FPU dispatch and output arbiter. `CMP` and `CLASSIFY` results go to the **integer** regfile, so the core must set the regfile-select bit in `tag_i` for them.

---

## References

"IEEE Standard for Floating-Point Arithmetic," in IEEE Std 754-2019 (Revision of IEEE 754-2008), pp. 1–84, 22 July 2019, doi: 10.1109/IEEESTD.2019.8766229.

A. Waterman and K. Asanović (eds.), *The RISC-V Instruction Set Manual, Volume I: User-Level ISA*, Version 2.2, May 2017, chapter 8 ("F" Standard Extension). Source of the sign-injection and min/max screenshots above.
