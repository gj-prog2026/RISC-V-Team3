# Stage 7: Quartus synthesis of the FPU

[← Previous: stage 6, arbiter and FPU top](../stage6_arbiter+top/README.md) · [FPU dev log index](../README.md)

Stages 2–6 only checked the FPU in simulation (Verilator + GoogleTest). Simulation shows the RTL computes the right values. It doesn't show what hardware the RTL turns into, or whether a synthesis tool keeps all of it. This stage runs `fpu_top` on its own through **Quartus Analysis & Synthesis** to answer three questions:

- does the whole FPU synthesise cleanly as written (no latches, no logic accidentally optimised away)?
- how much area does each unit use, and does that match the design?
- does the FMA's 24 × 24 mantissa multiply go into the FPGA's hard multipliers (DSP blocks)?

> **Status:** done. The first run synthesised, but `divsqrt_top` came out with far too few registers (section 3). The second run gives the expected numbers: **6,670 logic elements, 867 registers, 7 embedded 9-bit multiplier elements**, 0 errors. Only synthesis was run, not the fitter or timing analysis (section 6).

---

## 1. Setup

| Setting | Value |
|---|---|
| Tool | Quartus Prime 20.1.0 Build 711 Lite Edition |
| Board | Terasic DE10-Lite |
| Device | Intel MAX 10, `10M50DAF484C7G` (the FPGA on the DE10-Lite) |
| Top-level entity | `fpu_top` |
| Flow run | Analysis & Synthesis only |
| Sources | `rtl/fpu/common/*`, `rtl/fpu/{fma,divsqrt,noncomp,conv}/*`, `rtl/fpu/fpu_top.sv` |

`fpu_top` is synthesised as the top level, so every port becomes a device pin: 115 input pins (`operands_i` 3 × 32, `op_i`, `op_mod_i`, `rnd_mode_i`, `tag_i`, `in_valid_i`, `out_ready_i`, `flush_i`, `clk_i`, `rst`) and 46 output pins (`result_o`, `status_o`, `tag_o`, `out_valid_o`, `in_ready_o`, `busy_o`), giving **161 pins**. The pin count only matters for this standalone run. Once the FPU is inside the core, these become internal wires.

---

## 2. How to read the reports

Two reports are used:

- **Flow Summary:** totals for the whole design (logic elements, registers, pins, memory, multipliers).
- **Resource Utilization by Entity:** the same numbers split by hierarchy. Each cell is written as `total (own)`. `total` includes everything below that node in the hierarchy, and `(own)` is only the logic written directly in that module. So `fpu_top`'s `(246)` ALUTs are the dispatch decoder and output mux, and its `(0)` registers confirm the top adds no pipeline stage (as stated in stage 6).

**Combinational ALUTs** are the lookup tables used for logic. **Dedicated logic registers** are flip-flops. On MAX 10 each logic element has one 4-input LUT and one register, so "total logic elements" is roughly the ALUT count plus registers that couldn't share an LE with a LUT.

---

## 3. First run: divsqrt with too few registers

![Quartus flow summary and messages for the first (incorrect) synthesis run](images/quartus_fpu_top_wrong_synth.png)

The first run finished with **0 errors and 19 warnings**, which looked fine:

| Total logic elements | Total registers | Pins | Memory bits |
|---|---|---|---|
| 5,918 | 773 | 161 | 0 |

The problem shows up when the totals are split by unit:

![Resource utilization by entity, first run](images/quartus_synth_by_parts_1.png)

| Unit | Combinational ALUTs | Registers |
|---|---|---|
| `fpu_top` (total) | 5,878 | 773 |
| `conv_top` | 669 | 132 |
| **`divsqrt_top`** | **1,173** | **70** |
| `fma_top` | 3,625 | 529 |
| `fpu_arbiter` | 25 | 2 |
| `noncomp_top` | 146 | 40 |

### 3.1 Why 70 registers is wrong

The register count for `divsqrt_top` can be worked out from the RTL (stage 3):

| Register | Contents | Bits |
|---|---|---|
| `loop_reg` | `rem_L` 29, `div_L` 29, `quot_L` 26, `mask_L` 26, `exp_base_L` 10, `sign_res_L` 1, `rnd_mode_L` 3, `tag_L` 6, `is_sqrt_L` 1 | 131 |
| `out_reg` | `result_O` 32, `status_O` 5, `tag_O` 6 | 43 |
| `divsqrt_fsm` | state 2, `cnt` 4 | 6 |
| **Total in RTL** | | **180** |

Synthesis is allowed to remove a few of these. For example, `div_L` always has its top 3 bits and bottom 2 bits at 0 (`divisor_P = {3'b000, mant_b_P, 2'b00}`), so those 5 flip-flops are replaced by constants. That still leaves about 175. **70** is roughly what `out_reg` + FSM + the side signals (`exp_base`, `tag`, `rnd_mode`, …) need. In other words, the iteration datapath (remainder, divisor, quotient and mask, about 110 bits) had disappeared.

The ALUT count points the same way. 1,173 ALUTs is too few for PRE (two unpackers, special-case logic) **plus** two chained 29-bit `divsqrt_step` adders **plus** POST and the rounder. The message log also shows `26 registers lost all their fanouts during netlist optimizations`, which means Quartus found registers whose outputs reached nothing and deleted them, along with the logic feeding them.

This is the kind of fault simulation can't catch. Verilator ran the same divsqrt RTL through 60,000+ random cases in stage 3, but that says nothing about what a different tool, with different settings or a different file list, actually builds.

> **Cause / fix:** in the Quatus simulation, the genvar for the generate loop in divsqrt_top.sv must be declared outside of the loop.

### 3.2 What to check after every synthesis

From this run, the checklist for every later synthesis (including the full core) is:

1. Open **Resource Utilization by Entity**.
2. For every unit with state, compare the register count with what the RTL declares (as in the table above).
3. Search the messages for `lost all their fanouts`, `stuck at GND/VCC` and `inferred latch`, and account for each one.

---

## 4. Second run: correct synthesis

![Quartus flow summary, second (correct) synthesis run](images/quartus_fpu_top_correct_synth.png)

| Total logic elements | Total registers | Pins | Memory bits | Embedded multiplier 9-bit elements | PLLs |
|---|---|---|---|---|---|
| **6,670** | **867** | 161 | 0 | **7** | 0 |

![Resource utilization by entity, second run](images/quartus_synth_by_parts_2.png)

| Unit | Combinational ALUTs (own) | Registers (own) | Share of ALUTs | Share of registers |
|---|---|---|---|---|
| `fpu_top` (total) | 6,630 (246) | 867 (0) | 100 % | 100 % |
| `fma_top` | 3,691 (1) | 529 (0) | 55.7 % | 61.0 % |
| `divsqrt_top` | 1,856 (5) | 164 (0) | 28.0 % | 18.9 % |
| `conv_top` | 666 (105) | 132 (132) | 10.0 % | 15.2 % |
| `noncomp_top` | 146 (2) | 40 (0) | 2.2 % | 4.6 % |
| `fpu_arbiter` | 25 (25) | 2 (2) | 0.4 % | 0.2 % |

The units add up exactly: 246 + 3,691 + 1,856 + 666 + 146 + 25 = 6,630 ALUTs, and 529 + 164 + 132 + 40 + 2 = 867 registers.

### 4.1 Comparison with the first run

| Unit | ALUTs run 1 → run 2 | Registers run 1 → run 2 |
|---|---|---|
| `divsqrt_top` | 1,173 → 1,856 (**+683**) | 70 → 164 (**+94**) |
| `fma_top` | 3,625 → 3,691 (+66) | 529 → 529 |
| `conv_top` | 669 → 666 (−3) | 132 → 132 |
| `noncomp_top` | 146 → 146 | 40 → 40 |
| `fpu_arbiter` | 25 → 25 | 2 → 2 |
| `fpu_top` (own) | 240 → 246 | 0 → 0 |

**All 94 missing registers were in divsqrt**, and every other unit's registers are unchanged. The extra 683 ALUTs in divsqrt are the two chained step adders, the POST correction and the rounder that came back with those registers. The small ALUT changes in the FMA and the top are normal run-to-run variation in how Quartus packs logic, since their register counts are identical.

164 is now close to the ~175 expected from the RTL. The small gap is more constant or duplicate bits that Quartus merges (e.g. bits of `out_reg` that can only take a few values, and `mask_L` being one-hot).

### 4.2 Does each unit's size make sense?

- **FMA (56 % of the logic).** As expected, this is the largest unit. Even with the multiply in DSP blocks (section 5), it still has the 75-bit alignment window and shifter, the 76-bit adder, the leading-zero counter, the normalisation shifter and the rounder, all as LUTs. 529 registers is the 4 pipeline registers (UX, XA, AN, NR), each carrying wide intermediate values plus tag and flags.
- **Divsqrt (28 %).** Second largest, despite being multicycle. Two chained 29-bit steps are small, but PRE has two full unpackers (with subnormal pre-normalisation), POST has a variable subnormal shift, and the unit has its own rounder. Sharing the rounder or unpackers with the FMA would save area, but would couple the units' timing and handshakes, so they were kept separate on purpose (stage 1).
- **Conv (10 %).** Its own logic is mostly the two 32-bit barrel shifters (`F2I` right shift and `I2F` left shift). 132 registers is the two pipeline stages.
- **Noncomp (2 %).** Comparisons, min/max, sign injection and classify are just comparators and muxes. 40 registers matches `noncomp_out_reg` exactly: the RTL holds 32 (result) + 5 (flags) + 6 (tag) + 1 (valid) = 44 bits, but noncomp can only raise NV, so the other 4 flag bits are always 0 and Quartus replaces them with constants.
- **Arbiter.** 25 ALUTs for the 4-way round-robin search, and **2 registers**: exactly the `ptr` pointer (`PTR_WIDTH = 2`) from stage 6.

### 4.3 How much of the FPGA this uses

The DE10-Lite's `10M50DAF484C7G` has 49,760 logic elements, so the standalone FPU uses roughly **13 %** of the device. That leaves plenty of room for the rest of the pipelined core, the caches and the MDU.

---

## 5. Multiplier mapping (DSP blocks)

![Analysis & Synthesis DSP block usage summary](images/quartus_synth_dsp_blocks_fpu.png)

The message log shows Quartus inferred a megafunction from the FMA's multiply:

```
Inferred 1 megafunctions from design logic
Elaborated megafunction instantiation "fma_top:u_fma|fma_multiply:multiply_X|lpm_mult:Mult0"
```

The `a * b` in `fma_multiply` was recognised as a multiplier and mapped to the MAX 10 embedded multipliers instead of being built from LUTs.

| Statistic | Used |
|---|---|
| Simple multipliers (9-bit) | 1 |
| Simple multipliers (18-bit) | 3 |
| Embedded multiplier 9-bit elements | 7 |
| Unsigned embedded multipliers | 4 |
| Signed / mixed / variable sign | 0 |

**Why 3 × 18-bit + 1 × 9-bit.** The mantissa product is 24 × 24 bits (1.23 × 1.23 → 48-bit product). A MAX 10 embedded multiplier is at most 18 × 18, so Quartus splits each 24-bit operand into a high 18-bit part and a low 6-bit part:

```
a × b = (aH·2⁶ + aL) × (bH·2⁶ + bL)
      = aH·bH·2¹²  +  (aH·bL + aL·bH)·2⁶  +  aL·bL
        18 × 18        18 × 6   6 × 18      6 × 6
        18-bit         18-bit   18-bit      9-bit
```

The three products involving an 18-bit part each need an 18-bit multiplier (2 × 9-bit elements each), and the 6 × 6 product fits in one 9-bit element: 3 × 2 + 1 = **7 elements**. The partial products are then added together in LUTs. All 4 multipliers are **unsigned**, which matches the design: mantissas are magnitudes, and the sign is handled separately in `fma_sign_logic`.

This is the only multiplier in the FPU. Divsqrt uses adders and subtractors only (non-restoring division / restoring square root, stage 3), and conv uses shifters, so 7 elements is the expected total. The device has 144 embedded 18 × 18 multipliers (288 9-bit elements), so this is a very small share.

The note at the bottom of the report ("number of Embedded Multiplier Blocks used is only available after a successful fit") is why that row shows `--`: the fitter wasn't run.

---

## 6. What this stage doesn't cover

- **Timing.** Only Analysis & Synthesis was run. Without the fitter and TimingQuest there's no Fmax and no critical path. The likely critical paths are the FMA's NR stage (normalise → round) and divsqrt's POST + rounder, which is a long combinational chain in a single cycle.
- **Real pin assignment.** 161 pins only exist because `fpu_top` is the top level here. Inside the core this goes away.
- **Warnings.** The 19 warnings in the run still need to be gone through one by one and either fixed or explained (section 3.2).

---

## 7. Next steps

- **Run the fitter and timing analysis** on `fpu_top` with a clock constraint (`.sdc`) to get Fmax and the critical path, and to get the real embedded-multiplier block count.
- **If the FMA or divsqrt POST limits Fmax:** move the FMA register boundary (e.g. split normalise and round), or give divsqrt POST its own cycle (the FSM already has a separate `POST` state, so adding a register there only adds one cycle of latency).
- **Integrate into the pipelined core** (stage 6 contract) and repeat the checks from section 3.2 on the full design, comparing each FPU unit's register count with the numbers in section 4.
