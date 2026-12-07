# Stage 2: FMA unit (fused multiply-add)

The FMA is the main arithmetic unit of our RV32F FPU. This page explains what it computes, how a 32-bit float is built, and why each part of the 5-stage pipeline is designed the way it is.

---

## 1. What the unit does

The unit computes `(±)(a × b) (±) c` for single-precision floats, and **rounds only once, at the very end**.

| Instruction | Computes | Instruction | Computes |
|---|---|---|---|
| `fmadd.s`  | `a*b + c`    | `fadd.s` | `a + b` |
| `fmsub.s`  | `a*b - c`    | `fsub.s` | `a - b` |
| `fnmsub.s` | `-(a*b) + c` | `fmul.s` | `a * b` |
| `fnmadd.s` | `-(a*b) - c` | | |

**Why do we need fused instructions** A float can only hold about 7 significant decimal digits. Doing `a*b` and then `+c` as two separate instructions rounds twice. Rounding the product first can throw away exactly the digits that `+c` needed. Here is a decimal example with 3 significant digits:

```
a*b = 1.23 × 4.56 = 5.6088  → rounded 5.61
5.61 - 5.60 = 0.0100        (two roundings)
5.6088 - 5.60 = 0.0088      (fused: exact product, one rounding)
```

The fused result is correct; the unfused one is off by 14%. The FMA keeps the full product internally, so it only ever rounds once.

---

## 2. FP32 in one minute

A 32-bit float has three fields:

```
 31 | 30 ....... 23 | 22 ........................ 0
 s  |  exponent (8) |        mantissa (23)
```

value = (−1)^s × 1.mantissa × 2^(exponent − 127)

- **Bias 127:** the stored exponent is unsigned, so 127 means 2^0. Example: `1.0 = 0x3F800000` (exponent field 127).
- **Hidden bit:** a normal number always starts with `1.`, so that 1 is not stored. With the hidden bit, the mantissa is 24 bits.

The two extreme exponent values are reserved:

| Exponent field | Mantissa | Meaning |
|---|---|---|
| 0   | 0     | ±0 |
| 0   | ≠ 0   | **subnormal**: 0.mantissa × 2^−126 (no hidden 1; fills the gap near zero) |
| 1–254 | any | normal number |
| 255 | 0     | ±∞ |
| 255 | ≠ 0   | **NaN** (not a number). Bit 22 = 1 means *quiet* NaN (qNaN). Bit 22 = 0 means *signalling* NaN (sNaN), which raises the invalid flag when used. |

RISC-V says any NaN result is the **canonical NaN `0x7FC00000`**, no matter which NaN came in.

---

## 3. Interface

| Port | Width | Dir | Meaning |
|---|---|---|---|
| `operands_i[3]` | 3 × 32 | in | rs1, rs2, rs3 |
| `op_i` | 2 | in | `FMADD`, `FNMSUB`, `ADD`, `MUL` |
| `op_mod_i` | 1 | in | selects the variant: FMADD→FMSUB, FNMSUB→FNMADD, ADD→SUB |
| `rnd_mode_i` | 3 | in | RNE / RTZ / RDN / RUP / RMM. The core has already resolved `DYN`. |
| `tag_i` | 6 | in | destination register + regfile select. It travels with the instruction unchanged. |
| `in_valid_i` / `in_ready_o` | 1 / 1 | in / out | input handshake |
| `result_o` | 32 | out | rounded result |
| `status_o` | 5 | out | flags `{NV, DZ, OF, UF, NX}` |
| `tag_o` | 6 | out | tag of the instruction in `result_o` |
| `out_valid_o` / `out_ready_i` | 1 / 1 | out / in | output handshake |
| `busy_o` | 1 | out | some stage holds a valid instruction |

**Handshake.** A transfer happens on a clock edge only when `valid` and `ready` are both 1. On the input side, the core sends an instruction when `in_valid_i & in_ready_o`. On the output side, a result is taken when `out_valid_o & out_ready_i`. Until then the unit holds the result steady.

**Flags.** NV = invalid, DZ = divide by zero, OF = overflow, UF = underflow, NX = inexact. DZ is always 0 here because the FMA never divides.

---

## 4. Pipeline overview

```
          ┌─────────┐      ┌──────────┐      ┌─────────┐      ┌───────────┐      ┌─────────┐
 inputs ─►│ U       │─┤UX├►│ X        │─┤XA├►│ A       │─┤AN├►│ N         │─┤NR├►│ R       │─► result_o
          │ decode  │      │ multiply │      │ add /   │      │ lzc       │      │ round   │   status_o
          │ unpack  │      │ align c  │      │ subtract│      │ shift_exp │      │ flags   │   tag_o
          │ signs   │      │          │      │         │      │ normalise │      │ select  │
          │ exp cmp │      │          │      │         │      │           │      │ special │
          │ special │      │          │      │         │      │           │      │         │
          └─────────┘      └──────────┘      └─────────┘      └───────────┘      └─────────┘
               └──────── special_result / nv / tag / rnd_mode carried along ───────┘
```

- **5 stages, 4 pipeline registers** (`pipe_UX`, `pipe_XA`, `pipe_AN`, `pipe_NR`). An instruction accepted on one clock edge shows up on `result_o` 4 cycles later.
- **One result per cycle.** A new instruction can enter every cycle, so up to 5 instructions are in flight at once.
- **Why split it up:** the 24×24 multiplier, the 77-bit adder and the 101-bit shifter are each slow. If they were all in one cycle, the clock period would be their sum. Splitting them across stages lets the clock run at the speed of the slowest single stage.

**Global stall.** Every pipeline register shares one enable:

```
advance = out_ready_i | ~valid_R
```

The pipeline moves forward if the receiver can take the result, **or** if the last stage is empty (there is nothing to lose). Otherwise every stage freezes together, so no result can be overwritten or duplicated. `in_ready_o = advance`.

**No hazard unit inside.** No instruction ever reads another instruction's result inside the FMA. Each stage only works on its own data. Dependencies *between* instructions (RAW/WAW) are handled by the core's scoreboard before an instruction is issued.

---

## 5. Stage by stage

### 5.1 Decode and operand select (stage U)

All seven instructions are reduced to one form, `(±)(a × b) (±) c`. `decode` produces two sign controls (`neg_prod`, `neg_c`) and `operand_sel` picks a, b, c:

| Op | a | b | c | Why |
|---|---|---|---|---|
| fused | rs1 | rs2 | rs3 | |
| fadd/fsub | rs1 | **1.0** (`0x3F800000`) | rs2 | `x × 1.0 = x` exactly, so the multiplier just passes rs1 through |
| fmul | rs1 | rs2 | **−0** (`0x80000000`) | `x + (−0) = x` for every x, *including* −0. With +0 instead, `(−0) + (+0)` would give +0 and lose the product's sign. |

One datapath serves all seven instructions, so there is no separate adder or multiplier.

### 5.2 Unpack

Each operand is split into sign, a **10-bit signed exponent**, a 24-bit mantissa (hidden bit included) and class bits (zero, inf, NaN, qNaN, sNaN).

Subnormals need two adjustments:

1. **They use exponent 1, not 0.** Field 0 means a scale of 2^−126, the same scale as field 1. The only difference is that the hidden bit is 0.
2. **They are pre-normalised.** The mantissa is shifted left until its leading 1 is at bit 23, and the exponent is reduced by the same amount. For example, `0.0101 × 2^−126` becomes `1.01 × 2^−128`.

**Why pre-normalise:** after this, *every* mantissa looks like `1.xxx`. So every product lies in [1, 4), and every later stage can assume where the leading 1 is. The signed 10-bit exponent can go below 1, so no information is lost.

### 5.3 Signs

```
sign_prod = sa ^ sb ^ neg_prod      // sign of the product term
sign_c    = sc ^ neg_c              // sign of the c term
eff_sub   = sign_prod ^ sign_c      // 1 → magnitudes are subtracted
```

From here on the datapath only works with **magnitudes**. Whether to add or subtract is decided once, by `eff_sub`. For example, `fmsub` with c = −1 has `neg_c = 1` and `sc = 1`, so `sign_c = 0`: the two negatives cancel and the unit adds.

### 5.4 Exponent compare

The product and c have different exponents, so c must be shifted until the two line up. Example: 6 + 1 in binary is `110 + 001`, not `1.10 + 1.00`.

```
exp_prod = ea + eb − 127            // add exponents, remove one copy of the bias
d        = exp_prod − ec + 27       // how far to shift c right
shamt    = clamp(d, 0, 75)
exp_base = place value of the window's top bit (bit 74)
```

- **d ≤ 0** means c is so much larger that the whole product lies below c's rounding bits (see 5.6). Moving c further left would change nothing, so c stays at the top (`shamt = 0`) and `exp_base = ec`.
- **d ≥ 75** means c has slid entirely out of the window. All of it ends up in the sticky bit, so shifting further is pointless.
- If c is zero, its exponent means nothing, so `exp_base` follows the product.

### 5.5 Special cases (in parallel)

Some inputs have a fixed answer, so they are decided in stage U from the class bits. The answer is carried down the pipeline and **overrides** the datapath at the end. This keeps NaN and ∞ handling out of the arithmetic.

| Priority | Condition | Result | Flag |
|---|---|---|---|
| 1 | any NaN input, or invalid | canonical NaN | NV if any sNaN, **∞ × 0**, or **∞ − ∞** (inf product and inf c with `eff_sub`) |
| 2 | product is ∞ | ±∞ with `sign_prod` | – |
| 3 | c is ∞ | ±∞ with `sign_c` | – |
| 4 | product = 0 and c = 0 | ±0 (see below) | – |
| 5 | product = 0, c ≠ 0 | c with `sign_c` (exact) | – |

**Sign of an exact zero.** If both terms have the same sign, the result keeps that sign: (+0)+(+0) = +0 and (−0)+(−0) = −0. If they have opposite signs, the result is +0, except in round-down (RDN), where it is −0. `fmul` always takes the product's sign, so the dummy −0 used for c never leaks into the result.

### 5.6 Multiply and the alignment window (stage X)

`multiply` computes the exact 24×24 → 48-bit product. Both inputs are in [1, 2), so the product is in [1, 4): its units bit is bit 46 and bit 47 holds a possible "2s" bit.

The product and the shifted c are placed in a **75-bit window**:

```
 bit:  74 ............ 51   50   49   48  47  46 ............... 1    0
      ┌──────────────────┬────┬────┬────────────────────────────────┬────┐
      │   c  (24 bits)   │ g  │ r  │      product (48 bits)         │ st │
      └──────────────────┴────┴────┴────────────────────────────────┴────┘
       ▲                             ▲   ▲
       c's leading 1 when shamt=0    │   product units bit (47)
                                     product "2s" bit (48)
       ◄─────────── 27 = 24 + 2 + 1 ───────────►
                         c shifts right by shamt ──►
```

- **Why c starts at the top (the 27-bit head start).** c's leading bit sits 27 places above the product's units bit, so c only ever needs a **right** shift. A shifter that can only shift right is simpler and cheaper. 27 = 24 (c's mantissa) + 2 (guard and round slots) + 1 (the product's 2s bit). At d = 0, the top of the product sits just below c's round slot. If c were any bigger, the product would only affect the sticky bit, so there is no need to shift c left.
- **Why 75 bits.** 24 (c) + 2 (g, r) + 48 (product) + 1 (sticky) = 75.
- **Sticky slot (bit 0).** Bits of c that fall off the bottom are not thrown away. They are OR-ed into bit 0. Rounding only needs to know "was anything non-zero down there?", and one bit records that.

**Worked example, 2 × 3 + 1.** The exponent fields are ea = eb = 128 and ec = 127. Then exp_prod = 129 (×4), d = 129 − 127 + 27 = 29, and c's 1 lands on bit 74 − 29 = 45. The product 6 is `11` on bits 47 and 46 (4 and 2), and c is on bit 45 (1). Adding them gives `111` = 7.

### 5.7 Add / subtract (stage A)

The product is placed at bits [48:1] and combined with `c_al` using a 77-bit add or subtract. Two extra bits are needed: one for the carry and one to catch a borrow.

- If `eff_sub` is set and c was the larger term, the result comes out negative. The unit then takes its two's-complement **magnitude** and flips the sign: `result_sign = sign_prod ^ c_larger`.
- The 76-bit output has bit 75 as the carry bit, because adding two numbers can produce one extra bit (1.5 + 1.5 = 3 = `11`).
- `result_zero` marks exact cancellation (for example 1 − 1). The rounder needs it to choose between +0 and −0.

### 5.8 Leading-zero count and shift amount (stage N)

The sum can have its leading 1 anywhere. Subtraction can cancel many top bits: 1.0001 − 1.0000 = 0.0001. `lzc` counts the zeros above the leading 1, and `shift_exp` decides how far to shift:

```
shift = min(lz, exp_base)
exp   = exp_base + 1 − shift          // +1: bit 75 is one place above bit 74
```

- **Why `min`.** Each left shift lowers the exponent by one. The exponent must not go below 1, the smallest exponent a subnormal can have. So the shift stops there, and the leading 1 is left wherever it is. That is exactly what a subnormal is.
- **Negative shift.** If `exp_base` is already below 1 (the result is very tiny), `shift` is negative, which means a **right** shift that raises the exponent back up to 1.

For 2 × 3 + 1: the leading 1 is on bit 47, so lz = 75 − 47 = 28. That gives exp = 156 + 1 − 28 = 129, so the result is 1.11₂ × 2² = 7.

### 5.9 Normaliser

The 76-bit sum gets 25 zeros appended (the **catch zone**), making a 101-bit vector. That vector is shifted by `shift`. The rounder needs only three things, all read from the top of the vector:

```
 [100 ......... 77] [76] [75] [74 .................. 0]
   mantissa (24)     g    r    sticky = OR of all of these
```

**Why the catch zone is 25 (= 26 − 1).** Only the top 26 slots (24 mantissa + g + r) matter individually.

- A right shift of 1 to 25 moves the top result bit to somewhere between slot 99 and slot 75. It is still inside the top 26. The catch zone gives the low bits room to move into, so none of them are lost before sticky is computed.
- A right shift of 26 or more pushes *every* bit below r. The answer is then fixed: mantissa = g = r = 0 and sticky = OR of the whole result. So these shifts are clamped rather than built into the shifter, and 25 is the deepest shift the shifter must handle.

### 5.10 Rounder (stage R)

**Guard, round and sticky.** These three bits describe the part that is cut off, relative to one unit in the last place (ulp):

| g r s | Cut-off part is… |
|---|---|
| 0 0 0 | nothing: the result is exact |
| 0 x x (r or s set) | less than ½ ulp |
| 1 0 0 | exactly ½ ulp (a tie) |
| 1 x x (r or s set) | more than ½ ulp |

Decimal analogy: rounding 2.3**4**7 to one decimal place. The guard digit 4 says "below half", so the answer is 2.3.

**Rounding modes.** Each mode decides whether to add 1 to the mantissa:

| Mode | Name | Adds 1 to the mantissa when |
|---|---|---|
| RNE | nearest, ties to even | more than ½ ulp, or a tie and the mantissa is odd |
| RTZ | toward zero | never (just truncate) |
| RDN | toward −∞ | the result is negative and inexact |
| RUP | toward +∞ | the result is positive and inexact |
| RMM | nearest, ties away | ½ ulp or more (`g = 1`) |

**Mantissa carry.** Rounding `1.111…1` up gives `10.000…0`. The rounder shifts that right by one and adds 1 to the exponent. The same mechanism handles a subnormal `0.111…1` that rounds up to `1.000…0`: it becomes the smallest normal number without any extra logic.

**Overflow.** If the exponent is above 254 after rounding, the result is too big to represent. The mode decides what to return:

| Mode | Positive overflow | Negative overflow |
|---|---|---|
| RNE, RMM | +∞ | −∞ |
| RTZ | +max finite | −max finite |
| RDN | +max finite | −∞ |
| RUP | +∞ | −max finite |

Max finite is `0x7F7FFFFF`.

**Exact zero** (from cancellation) is +0, except in RDN, where it is −0.

**Subnormal packing.** If the rounded mantissa's leading bit is still 0, the exponent field is written as 0. Field 0 has the same 2^−126 scale as field 1, so the value does not change.

**Flags:**

| Flag | Rule |
|---|---|
| OF | exponent > 254 after rounding |
| NX | `g \| r \| s \| OF`: something was lost |
| UF | *tiny* and inexact |

**Tininess, and why it uses 24-bit precision.** RISC-V says a result is "tiny" if, **after rounding** with an unbounded exponent range (that is, still at full 24-bit precision), it would be below 2^−126. For a subnormal, the stored mantissa is 0.1xxx…, which has only 23 useful bits. With an unbounded exponent it would be normalised one place further, so g becomes the last mantissa bit, r becomes the new guard and s stays sticky. So the rounder asks: "would `1.xxx…x g` (24 bits), rounded with r and s, carry up to 2^−126?" Only if all those bits are 1 *and* that rounding rounds up is the result not tiny. A value that only reaches 2^−126 because the stored subnormal lost a bit is still tiny, and UF is raised.

**Output select.** If the special-case path fired, `result_o = special_result` and `status_o = {NV, 0000}`. Otherwise `result_o` is the rounded value and `status_o = {0, 0, OF, UF, NX}`.

---

## 6. Parameters (`fpu_pkg.sv`)

| Parameter | Value | Where it comes from |
|---|---|---|
| `DATA_WIDTH` | 32 | FP32 |
| `EXP_WIDTH` | 8 | exponent field |
| `MANT_WIDTH` | 23 | stored mantissa |
| `FULL_MANT_WIDTH` | 24 | + hidden bit |
| `EXP_SIGN_WIDTH` | 10 | signed exponent; holds intermediates from about −200 to +410 |
| `PROD_WIDTH` | 48 | 2 × 24 |
| `WINDOW_WIDTH` | 75 | 3 × 24 + 3 = c (24) + g, r (2) + product (48) + sticky (1) |
| `SUM_WIDTH` | 76 | window + carry bit |
| `SHAMT_WIDTH` | 7 | ⌈log₂(75 + 1)⌉: shifts 0…75 |
| `LZC_WIDTH` | 7 | ⌈log₂(76 + 1)⌉: counts 0…76 |
| `EXP_MAX` | 254 | largest finite exponent field (255 is reserved for ∞/NaN) |

All the window sizes come from `FULL_MANT_WIDTH`, so the same structure would scale to another format.

---

## 7. File map

| File | Role |
|---|---|
| `rtl/fpu/fpu_pkg.sv` | widths, op and rounding-mode enums, class struct, canonical NaN |
| `fma/decode.sv` | op + op_mod → `neg_prod`, `neg_c`, `op_sel` |
| `fma/operand_sel.sv` | picks a, b, c (inserts 1.0 or −0) |
| `fma/unpack.sv` | splits fields, classifies, pre-normalises subnormals |
| `fma/sign_logic.sv` | `sign_prod`, `sign_c`, `eff_sub` |
| `fma/exp_compare.sv` | alignment shift and `exp_base` |
| `fma/special_case_logic.sv` | NaN / ∞ / zero results and NV |
| `fma/multiply.sv` | 24×24 → 48-bit product |
| `fma/align_shifter.sv` | places c in the 75-bit window, with sticky |
| `fma/add_sub.sv` | magnitude add or subtract, result sign, zero detect |
| `fma/lzc.sv` | leading-zero count of the 76-bit sum |
| `fma/shift_exp.sv` | normalising shift (bounded) and result exponent |
| `fma/normaliser.sv` | shift + catch zone → mantissa, g, r, s |
| `fma/rounder.sv` | 5 rounding modes, packing, OF/UF/NX |
| `fma/pipe_UX/XA/AN/NR.sv` | pipeline registers with a shared enable |
| `fma/fma_top.sv` | wires the stages together, stall logic, output select |

---

## 8. Verification

Every testbench uses **Verilator + GoogleTest**. Each datapath module has its own directed testbench, and `fma_top` is tested as a whole against the host CPU's `fmaf`. The host is IEEE-754 correct, uses the same tininess-after-rounding rule, and reports flags through `fetestexcept`.

| Testbench | Tests | Focus |
|---|---|---|
| `unpack_tb` | 17 | classes, hidden bit, subnormal pre-normalisation |
| `sign_logic_tb` | 12 | all sign / op combinations |
| `exp_compare_tb` | 15 | d ≤ 0, mid-range, clamp at 75, c = 0 |
| `align_shifter_tb` | 11 | placement and sticky collection |
| `add_sub_tb` | 15 | carry, borrow, c larger, cancellation |
| `lzc_tb` | 12 | every region of the 76-bit sum |
| `normaliser_tb` | 17 | left and right shifts, catch zone, clamp |
| `rounder_tb` | 33 | each mode, ties, overflow by mode, subnormals, tininess |
| `fma_top_tb` | 33 | all 7 ops, special cases, RMM / RNE ties, heavy cancellation, **20,000 random cases** (all ops, RNE/RTZ/RDN/RUP, with frequent edge values), back-to-back issue, stall holding results |

**Build and run** (each module has its own script):

```bash
cd tb/fpu/fma && ./verify_fma_top.sh     # or ./verify_<module>.sh
```

### Results

**unpack**

![unpack testbench passing](images/fma_verify_unpack_pass.png)

**sign_logic**

![sign_logic testbench passing](images/fma_verify_sign_logic_pass.png)

**exp_compare**

![exp_compare testbench passing](images/fma_verify_exp_compare_pass.png)

**align_shifter**

![align_shifter testbench passing](images/fma_verify_align_shifter_pass.png)

**add_sub**

![add_sub testbench passing](images/fma_verify_add_sub_pass.png)

**lzc**

![lzc testbench passing](images/fma_verify_lzc_pass.png)

**normaliser**

![normaliser testbench passing](images/fma_verify_normaliser_pass.png)

**rounder**

![rounder testbench passing](images/fma_verify_rounder_pass2.png)

**fma_top** (full unit, including the random, back-to-back and stall tests)

![fma_top testbench passing](images/fma_verify_fma_top_pass.png)
