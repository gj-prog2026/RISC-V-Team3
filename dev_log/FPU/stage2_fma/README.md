# Stage 2: FMA unit (fused multiply-add)

[← Previous: stage 1, planning](../stage1_planning/README.md) · [FPU dev log index](../README.md)

The FMA is the main arithmetic unit of our RV32F FPU. This page explains what it computes and why each part of the 5-stage pipeline is designed the way it is.

The FMA top is laid out like this:

![fma top structure](images/fma_top_structure.jpeg)

---

## 1. What the unit does

The unit computes `(±)(a × b) (±) c` for single-precision floats, and **rounds only once, at the very end**.

![fma instruction structure](images/fma_instr_structure.png)

| Instruction | Computes | Instruction | Computes |
|---|---|---|---|
| `fmadd.s`  | `a*b + c`    | `fadd.s` | `a + b` |
| `fmsub.s`  | `a*b - c`    | `fsub.s` | `a - b` |
| `fnmsub.s` | `-(a*b) + c` | `fmul.s` | `a * b` |
| `fnmadd.s` | `-(a*b) - c` | | |

**Why "fused" matters.** Doing `a*b` and then `+c` as two separate instructions rounds twice. Rounding the product first may throw away the digits that `+c` needed, leading to an inaccurate result.

---

## 2. Pipeline overview

The 5 stages are:

| Stage | Does |
|---|---|
| U | decode, operand select, unpack, signs, exponent compare, special cases |
| X | multiply, align c |
| A | add / subtract |
| N | leading-zero count, shift amount, normalise |
| R | round, flags, output select |

An instruction accepted on one clock edge appears on `result_o` 4 cycles later, and a new instruction can enter every cycle.

**Global stall.** Every pipeline register shares one enable:

```
advance = out_ready_i | ~valid_R
```

The pipeline moves forward if the receiver can take the result, **or** if the last stage is empty (there is nothing to lose). Otherwise every stage freezes together, so no result can be overwritten or duplicated. `in_ready_o = advance & ~flush_i`: `flush_i` clears every pipeline register, and no new instruction is accepted in that cycle.

---

## 3. Components inside

### 3.1 Decode and operand select (stage U)

All seven instructions are reduced to one form, `(±)(a × b) (±) c`. `fma_decode` produces two sign controls (`neg_prod`, `neg_c`) and `fma_operand_sel` picks a, b, c:

| Op | a | b | c | Why |
|---|---|---|---|---|
| fused | rs1 | rs2 | rs3 | |
| fadd/fsub | rs1 | **1.0** (`0x3F800000`) | rs2 | `x × 1.0 = x` exactly, so the multiplier just passes rs1 through |
| fmul | rs1 | rs2 | **−0** (`0x80000000`) | `x + (−0) = x` for every x, *including* −0. With +0 instead, `(−0) + (+0)` would give +0 and lose the product's sign. |

One datapath serves all seven instructions, so there is no separate adder or multiplier.

### 3.2 Unpack

Each operand is split into sign, a **10-bit signed exponent**, a 24-bit mantissa (hidden bit included) and class bits (zero, inf, NaN, qNaN, sNaN).

Subnormals need two adjustments:

1. **They use exponent 1, not 0.** Field 0 means a scale of 2^−126, the same scale as field 1. The only difference is that the hidden bit is 0.
2. **They are pre-normalised.** The mantissa is shifted left until its leading 1 is at bit 23, and the exponent is reduced by the same amount. For example, `0.0101 × 2^−126` becomes `1.01 × 2^−128`.

The task of `fpu_unpack.sv` also includes pre-normalisation:

```systemverilog
prenorm_shamt = '0;
if (mant[FULL_MANT_WIDTH-1] == 1'b0) begin
    for (int i = FULL_MANT_WIDTH - 1; i >= 0; i--) begin
        if (mant[i]) break;
        else prenorm_shamt = prenorm_shamt + (EXP_SIGN_WIDTH)'(1);   // (___)'(_) is a size cast
    end
    exp  = exp - prenorm_shamt;
    mant = mant << prenorm_shamt;
end
```

**Why pre-normalise:** to make every mantissa with hidden bit look like `1.xxx`. So every product lies in [1, 4), and every later stage can assume where the leading 1 is. This matters most for subnormals: if a mantissa stays `0.xxx`, the product's leading 1 can sit as low as bit 24. The normaliser then reads bit 0, the sticky slot, as the guard bit g, so a "something tiny" bit is treated as half an ulp and the result rounds wrongly.

### 3.3 Signs

```
sign_prod = sa ^ sb ^ neg_prod      // sign of the product term
sign_c    = sc ^ neg_c              // sign of the c term
eff_sub   = sign_prod ^ sign_c      // 1 → magnitudes are subtracted
```

From here on the datapath only works with **magnitudes**. Whether to add or subtract is decided once, by `eff_sub`. For example, `fmsub` with c = −1 has `neg_c = 1` and `sc = 1`, so `sign_c = 0`: the two negatives cancel and the unit adds.

### 3.4 Exponent compare

The product and c have different exponents, so c must be shifted until the two line up. Example: 6 + 1 in binary is `110 + 001`, not `1.10 + 1.00`.

```
exp_prod = ea + eb − 127            // add exponents, remove one copy of the bias
d        = exp_prod − ec + 27       // how far to shift c right
shamt    = clamp(d, 0, 75)
exp_base = place value of the window's top bit (bit 74)
```

- **d ≤ 0**: c is so much larger that the whole product lies below c's rounding bits (see 3.6). Moving c further left would change nothing, so c stays at the top (`shamt = 0`) and `exp_base = ec`.
- **d ≥ 75**: c has slid entirely out of the window. All of it ends up in the sticky bit, so shifting further is pointless.
- If c is zero, its exponent means nothing, so `exp_base` follows the product.

**Initial test bug**:
![alt text](images/fma_top_fail2.png)
The bugs were found in the testbench for fma top testbench not the individual module's testbench which were created after the top failed with the aim of finding where the bug was in the FMA. 

```
[ RUN      ] TestFMA.CMuchBigger
../fma_top_tb.cpp:142: Failure
Expected equality of these values:
  hw.result
    Which is: 1065353216        // 0x3F800000 = 1.0
  sw.result
    Which is: 1317011456        // 0x4E800000 = 2^30
a=3f800000 b=3f800000 c=4e800000
[  FAILED  ] TestFMA.CMuchBigger (0 ms)
```

The test `CMuchBigger` failed because the result was 1 even though it should have been 2^30. Problem was comfirmed with the exp_compare_tb.cpp (I forgot to take pictures at the time, only copied the terminal output as text):

```
../exp_compare_tb.cpp:122: Failure
Expected equality of these values:
  top->shamt
    Which is: 'J' (74, 0x4A)
  m.shamt
    Which is: 0
ec=208 zero_c=0
../exp_compare_tb.cpp:123: Failure
Expected equality of these values:
  exp_base()
    Which is: 154
  m.exp_base
    Which is: 208
ec=208 zero_c=0
...
  top->shamt
    Which is: 'm' (109, 0x6D)
  m.shamt
    Which is: 0
ea=11 eb=15 ec=201 zc=false
...
[  FAILED  ] TestExpCompare.CMuchBigger
[  FAILED  ] TestExpCompare.CHugeProductTiny
[  FAILED  ] TestExpCompare.ZeroCUsesProductExponent
[  FAILED  ] TestExpCompare.NegativeExpProd
[  FAILED  ] TestExpCompare.SweepEc
[  FAILED  ] TestExpCompare.RandomAgainstModel
```
The expected shamt is 0 but actual shamt is 74. This means the first conditional was skipped because if c is much bigger than product, d would be negative. Reviewing the code at the time:

```systemverilog
// d is declared: logic signed [EXP_SIGN_WIDTH-1:0] d;
// d = exp_prod - ec + HEAD;      (HEAD = 27, MAX_SHIFT = 75, both signed)

always_comb begin
    if(d <= {EXP_SIGN_WIDTH{1'sd0}}) begin
        shamt = 7'b0;
        exp_base = (is_zero_c == 1'b1) ? exp_prod + HEAD: ec_s;
    end
    else if(d < MAX_SHIFT) begin
        shamt = d[SHAMT_WIDTH-1:0];
        exp_base = exp_prod + HEAD;
    end
    else begin
        shamt = SHAMT_WIDTH'(MAX_SHIFT);
        exp_base = exp_prod + HEAD;
    end
end
```
I found the issue - the negative comparison failed because multiplication of bits would render it unsigned. The entire comparison compares magnitude only then. this made comparison skip the first brnach and enter second branch. shamt becomes the value d (74) so c is basically shifted entirely out of the window

The fix was just to change this line
```systemverilog
if(d <= {EXP_SIGN_WIDTH{1'sd0}}) begin
```
into this:
```systemverilog
if(d <= (EXP_SIGN_WIDTH)'(0)) begin
```

### 3.5 Special cases

Some inputs have a fixed answer, so they are decided in stage U from the class bits. The answer is carried down the pipeline and **overrides** the datapath at the end. This keeps NaN and ∞ handling out of the arithmetic.

| Priority | Condition | Result | Flag |
|---|---|---|---|
| 1 | any NaN input, or invalid | canonical NaN | NV if any sNaN, **∞ × 0**, or **∞ − ∞** (inf product and inf c with `eff_sub`) |
| 2 | product is ∞ | ±∞ with `sign_prod` | – |
| 3 | c is ∞ | ±∞ with `sign_c` | – |
| 4 | product = 0 and c = 0 | ±0 (see below) | – |
| 5 | product = 0, c ≠ 0 | c with `sign_c` (exact) | – |

**Sign of an exact zero.** If both terms have the same sign, the result keeps that sign: (+0)+(+0) = +0 and (−0)+(−0) = −0. If they have opposite signs, the result is +0, except in round-down (RDN), where it is −0. `fmul` always takes the product's sign, so the dummy −0 used for c never leaks into the result.

### 3.6 Multiply and the alignment window (stage X)

`fma_multiply` computes the exact 24×24 → 48-bit product. Both inputs are in [1, 2), so the product is in [1, 4): in the product's own bits, the units bit is bit 46 and bit 47 holds a possible "2s" bit. The product is placed one bit up in the window, so these become window bits 47 and 48.

The product and the shifted c are placed in a **75-bit window**:

![alt text](images/fma_alignment_window.jpeg)
>Note: above is the window mentioned in exponent compare module subsection

In `fpu_pkg.sv`:

```systemverilog
localparam int WINDOW_WIDTH = 3*FULL_MANT_WIDTH + 3;     // alignment window (bit 0 = sticky slot)
```

In `fma_align_shifter.sv`:

```systemverilog
assign total_tmp = {mant_c, {(WINDOW_WIDTH-FULL_MANT_WIDTH){1'b0}}, {WINDOW_WIDTH{1'b0}}};

always_comb begin
    {c_al, tmp} = total_tmp >> shamt;
    sticky  = |tmp;
    c_al[0] = sticky | c_al[0];
end
```

- **Why 75 bits.** 24 (c) + 2 (gap) + 48 (product) + 1 (sticky) = 75 = 3 × 24 + 3.
- **The two gap bits (50, 49).** When c is much bigger (d ≤ 0), the mantissa comes from bits 74..51, so bits 50 and 49 become g and r. Leaving them empty keeps the product below g and r, so it can only affect sticky (or, in a subtract, cause the borrow).
- **`{c_al, tmp} = total_tmp >> shamt`.** The shift runs over a double-width vector: `c_al` is the window, and `tmp` catches every bit shifted out of it, so they can be ORed into the sticky slot instead of lost.
- **Why c starts at the top (the 27-bit head start).** c's leading bit sits 27 places above the product's units bit, so c only ever needs a **right** shift. A shifter that can only shift right is simpler and cheaper. 27 = 24 (c's mantissa) + 2 (gap) + 1 (the product's 2s bit). At d = 0, the top of the product sits just below the gap. If c were any bigger, the product would only affect the sticky bit, so there is no need to shift c left.
- **Sticky slot (bit 0).** Bits of c that fall off the bottom are not thrown away. They are ORed into bit 0. Rounding only needs to know "was anything non-zero down there?", and one bit records that.

### 3.7 Add / subtract (stage A)

The product is placed at bits [48:1] and combined with `c_al` using a 77-bit add or subtract. Two extra bits are needed: one for the carry and one to catch a borrow.

- If `eff_sub` is set and c was the larger term, the result comes out negative. The unit then takes its two's-complement **magnitude** and flips the sign: `result_sign = sign_prod ^ c_larger`.
- The 76-bit output has bit 75 as the carry bit, because adding two numbers can produce one extra bit (1.5 + 1.5 = 3 = `11`).
- `result_zero` marks exact cancellation (for example 1 − 1). The rounder needs it to choose between +0 and −0.

### 3.8 Leading-zero count and shift amount (stage N)

The sum can have its leading 1 anywhere. Subtraction can cancel many top bits: 1.0001 − 1.0000 = 0.0001. `fpu_lzc` counts the zeros above the leading 1, and `fma_shift_exp` decides how far to shift:

```
shift = min(lz, exp_base)
exp   = exp_base + 1 − shift          // +1: bit 75 is one place above bit 74
```

- **Why `min`.** Each left shift lowers the exponent by one. The exponent must not go below 1, the smallest exponent a subnormal can have. So the shift stops there, and the leading 1 is left wherever it is. That is exactly what a subnormal is.
- **Negative shift.** If `exp_base` is already below 1 (the result is very tiny), `shift` is negative, which means a **right** shift that raises the exponent back up to 1.

For 2 × 3 + 1: the leading 1 is on bit 47, so lz = 75 − 47 = 28. That gives exp = 156 + 1 − 28 = 129, so the result is 1.11₂ × 2² = 7.

### 3.9 Normaliser

The 76-bit sum gets 25 zeros appended (the **catch zone**), making a 101-bit vector. That vector is shifted by `shift`. The rounder needs only three things, all read from the top of the vector:

![alt text](images/fma_normaliser_window.jpeg)
**Why the catch zone is 25 (= 26 − 1).** Only the top 26 slots (24 mantissa + g + r) matter individually.

- A right shift of 1 to 25 moves the top result bit to somewhere between slot 99 and slot 75. It is still inside the top 26. The catch zone gives the low bits room to move into, so none of them are lost before sticky is computed.
- A right shift of 26 or more pushes *every* bit below r. The answer is then fixed: mantissa = g = r = 0 and sticky = OR of the whole result. So these shifts are clamped rather than built into the shifter, and 25 is the deepest shift the shifter must handle.

### 3.10 Rounder (stage R)

**Guard, round and sticky.** These three bits describe the part that is cut off, relative to one unit in the last place (ulp):

| g r s | Cut-off part is… |
|---|---|
| 0 0 0 | nothing: the result is exact |
| 0 x x (r or s set) | less than half ulp |
| 1 0 0 | exactly half ulp (a tie) |
| 1 x x (r or s set) | more than half ulp |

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

**Tininess, and why it uses 24-bit precision.** RISC-V says a result is "tiny" if, **after rounding** with an unbounded exponent range (that is, still at full 24-bit precision), it would be below 2^−126. For a subnormal, the stored mantissa is 0.xxx…, which has only 23 useful bits. With an unbounded exponent it would be normalised one place further, so g becomes the last mantissa bit, r becomes the new guard and s stays sticky. So the rounder asks: "would `1.xxx…x g` (24 bits), rounded with r and s, carry up to 2^−126?" Only if all those bits are 1 *and* that rounding rounds up is the result not tiny. A value that only reaches 2^−126 because the stored subnormal lost a bit is still tiny, and UF is raised.

**Output select.** If the special-case path fired, `result_o = special_result` and `status_o = {NV, 0000}`. Otherwise `result_o` is the rounded value and `status_o = {0, 0, OF, UF, NX}`.

---

## 4. File map

| File | Role |
|---|---|
| `rtl/fpu/common/fpu_pkg.sv` | widths, op and rounding-mode enums, class struct, canonical NaN |
| `rtl/fpu/common/fpu_unpack.sv` | splits fields, classifies, pre-normalises subnormals |
| `rtl/fpu/common/fpu_lzc.sv` | leading-zero count of the 76-bit sum |
| `rtl/fpu/common/fpu_rounder.sv` | 5 rounding modes, packing, OF/UF/NX |
| `rtl/fpu/fma/fma_decode.sv` | op + op_mod → `neg_prod`, `neg_c`, `op_sel` |
| `rtl/fpu/fma/fma_operand_sel.sv` | picks a, b, c (inserts 1.0 or −0) |
| `rtl/fpu/fma/fma_sign_logic.sv` | `sign_prod`, `sign_c`, `eff_sub` |
| `rtl/fpu/fma/fma_exp_compare.sv` | alignment shift and `exp_base` |
| `rtl/fpu/fma/fma_special_case.sv` | NaN / ∞ / zero results and NV |
| `rtl/fpu/fma/fma_multiply.sv` | 24×24 → 48-bit product |
| `rtl/fpu/fma/fma_align_shifter.sv` | places c in the 75-bit window, with sticky |
| `rtl/fpu/fma/fma_add_sub.sv` | magnitude add or subtract, result sign, zero detect |
| `rtl/fpu/fma/fma_shift_exp.sv` | normalising shift (bounded) and result exponent |
| `rtl/fpu/fma/fma_normaliser.sv` | shift + catch zone → mantissa, g, r, s |
| `rtl/fpu/fma/fma_pipe_UX/XA/AN/NR.sv` | pipeline registers with a shared enable |
| `rtl/fpu/fma/fma_top.sv` | wires the stages together, stall logic, output select |

---

## 5. Verification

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
| `fma_top_tb` | 36 | all 7 ops, special cases, RMM / RNE ties, heavy cancellation, **20,000 random cases** (all ops, RNE/RTZ/RDN/RUP, with frequent edge values), back-to-back issue, stall holding results, flush |

### 5.1 One example per testbench

Each testbench has two helpers: `set(...)` drives the inputs and evaluates the module, and `check(...)` compares the outputs with expected values.

**`unpack_tb`**: the smallest subnormal `0x00000001` has its only 1 at bit 0, so it is shifted left by 23. The mantissa becomes `0x800000` (1.000…) and the exponent becomes 1 − 23 = −22.

```cpp
TEST_F(TestUnpack, SmallestSubnormal) {     // k = 23
    set(0x00000001);
    check(0, -22, 0x800000, CLS_NONE);      // sign, exp, mant, class bits
}
```

**`sign_logic_tb`**: the module has only 5 input bits, so all 32 combinations are checked against the three equations.

```cpp
TEST_F(TestSignLogic, Exhaustive) {
    for (int i = 0; i < 32; i++) {
        bool sa = i & 1, sb = (i >> 1) & 1, sc = (i >> 2) & 1;
        bool np = (i >> 3) & 1, nc = (i >> 4) & 1;
        bool sp  = sa ^ sb ^ np;
        bool sce = sc ^ nc;
        set(sa, sb, sc, np, nc);
        EXPECT_EQ(top->sign_prod,  sp)        << "i=" << i;
        EXPECT_EQ(top->sign_c_eff, sce)       << "i=" << i;
        EXPECT_EQ(top->eff_sub,    sp ^ sce)  << "i=" << i;
    }
}
```

**`exp_compare_tb`**: 1.0 × 1.0 + 2^30. Here exp_prod = 127, so d = 127 − 157 + 27 = −3. c must stay at the top (`shamt = 0`) and the window takes c's exponent (`exp_base = 157`). The test checks that a negative d is handled as signed.

```cpp
TEST_F(TestExpCompare, CMuchBigger) {     // 1*1 + 2^30: d = -3
    set(127, 127, 157, 0);                // ea, eb, ec, is_zero_c
    check(0, 157);                        // shamt, exp_base
}
```

**`align_shifter_tb`**: c = `0x800001` starts with its LSB on bit 51. A shift of 52 moves the hidden bit to bit 22 and pushes the LSB past bit 0, so it must appear in the sticky slot.

```cpp
TEST_F(TestAlign, ShiftOutOneBitSetsSticky) {
    set(0x800001, 52);                    // mant_c, shamt
    check(bit(22) | bit(0));              // expected c_al
}
```

**`add_sub_tb`**: product 1.0 minus c 2.0 is negative, so the module must return the magnitude (1.0, on bit 47) and flip the sign.

```cpp
TEST_F(TestAddSub, OneMinusTwo) {
    set(1, 0, PROD_ONE, C_ONE << 1);      // eff_sub, sign_prod, prod = 1.0, c_al = 2.0
    check(bit(47), 1, 0);                 // |result|, result_sign, result_zero
}
```

**`lzc_tb`**: for a single 1 at bit i, the count must be 75 − i. The test walks all 76 positions.

```cpp
TEST_F(TestLzc, EveryPosition) {
    for (int i = 0; i < SUM_WIDTH; i++) {
        set(bit(i));
        EXPECT_EQ(top->lead_zero, SUM_WIDTH - 1 - i) << "bit=" << i;
    }
}
```

**`normaliser_tb`**: a right shift of 3. The leading 1 (bit 75) moves to mantissa bit 20 (`0x100000`), and bit 0 is pushed into the catch zone, where it must still show up as sticky.

```cpp
TEST_F(TestNormaliser, RightShiftIntoCatchZone) {
    set(bit(75) | bit(0), -3);            // result, shift (negative = right)
    check(0x100000, 0, 0, 1);             // mant, g, r, s
}
```

**`rounder_tb`**: the largest subnormal plus a sticky bit, in RUP, rounds up to the smallest normal `0x00800000`. At 24-bit precision it would still be below 2^−126, so UF must be set along with NX.

```cpp
TEST_F(TestRounder, TinyAfterRoundingStillUF) {
    set(1, RUP, 0, 0, 0x7FFFFF, 0, 0, 1); // exp, mode, sign, zero, mant, g, r, s
    check(0x00800000, F_UF | F_NX);
}
```

**`fma_top_tb`**: the random test. Each case picks an op, a rounding mode and three operands (1 in 8 is an edge value such as ±0, ±∞, NaN or a subnormal). It then runs the case on the RTL and on the host. A NaN result must be the canonical NaN; anything else must match bit for bit, flags included.

```cpp
for (int i = 0; i < 20000 && failures < 20; i++) {
    uint8_t op = rng() % 4;
    bool    mod = (op == MUL) ? 0 : (rng() & 1);
    uint8_t rm = rng() % 4;                      // RNE..RUP
    uint32_t a = pick(), b = pick(), c = pick();

    Out hw = run(op, mod, rm, a, b, c);          // RTL
    Out sw = reference(op, mod, rm, a, b, c);    // host fmaf + fetestexcept
    bool ok = is_nan_bits(sw.result) ? (hw.result == CANON_NAN) : (hw.result == sw.result);
    ok = ok && (hw.status == sw.status);
    ...
}
```

### 5.2 Build and run

Each module has its own script:

```bash
cd tests/tb/fpu/fma
./verify_fma_top.sh     # or ./verify_<module>.sh
```

### 5.3 Results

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

---

[Next: stage 3, div/sqrt →](../stage3_divsqrt/README.md)
