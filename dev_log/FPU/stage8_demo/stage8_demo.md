# Stage 8: FPU demo on the Vbuddy (lemniscate)

Stages 2–7 tested the FPU with unit tests and synthesis. This stage puts it to work on a visible task: `fpu_top` computes the points of a **lemniscate** (an ∞ shape), and the Vbuddy draws them.

> **Status:** done. 240 points, **2,911 FPU ops, 0 mismatches** against C++ `float`. The ∞ is shown on the Vbuddy and checked in Desmos.

---

## 1. What the FPU computes

The curve is

```
x(t) = cos t / (1 + sin²t)
y(t) = sin t · cos t / (1 + sin²t)        t = 0 … 2π, 240 steps
```

The FPU has no sin or cos, so `cos t` and `sin t` are updated each step by a small rotation (δ = 2π/240):

```
c' = c·cosδ − s·sinδ      (MUL, then FMSUB)
s' = s·cosδ + c·sinδ      (MUL, then FMADD)
```

Each step then uses only FPU instructions:

| Step | Op | Unit |
|---|---|---|
| rotate c, s | 2 × MUL, FMSUB, FMADD | FMA |
| d = 1 + s² | FMADD | FMA |
| x = c / d, y = s·c / d | MUL, 2 × DIV | FMA, divsqrt |
| screen value = x·100 + 128, y·300 + 128 | 2 × FMADD | FMA |
| round to an integer pixel | 2 × F2I | conv |

That's 12 ops per step × 240 = 2,880. On top of that, one I2F makes the 128 offset, and every 24 steps a drift check computes `sqrt(c² + s²)` (MUL, FMADD, SQRT) to confirm the rotation stays on the unit circle. That adds 1 + 30, giving **2,911 ops** in total.

Several ops are issued before their results are read (for example, both MULs of the rotation), so the units overlap and results can come back out of order. That exercises the tags and the arbiter from stage 6.

---

## 2. Checking the results

Every FPU result is compared **bit for bit** with the same operation in C++ (`std::fmaf`, `/`, `std::sqrt`, `nearbyintf`), using round-to-nearest-even. The test passes only if:

- there are 0 mismatches,
- `I2F(128)` gives `0x43000000`,
- no NV, DZ or OF flags are raised (NX is expected, because most results are rounded).

The testbench also writes `lemniscate.csv` with `k`, the raw bits, `x`, `y`, the pixel values `px`, `py` and the mismatch count, so the results can be plotted outside the simulation.

---

## 3. Showing it on the Vbuddy

### 3.1 Original version: x(t) and y(t)

`run_lemniscate.sh` (by Ginger) plots y and x **against time** on two screens. `vbdPlot()` can only put one dot in the next column, so this is the natural first version. It doesn't show the ∞: y(t) is two waves, and x(t) is one big V.

Video: [`fpu_lemniscate_vbuddy_xt_yt.mp4`](../../../tests/Video_Evidence/fpu_lemniscate_vbuddy_xt_yt.mp4)

### 3.2 y against x: the ∞

`run_lemniscate_y_vs_x.sh` uses the same FPU code but draws **y against x**. The problem is that `vbdPlot()` always moves one column to the right, so it can't place a dot at a chosen (x, y). The workaround:

1. Group the FPU's `px` values into 2-pixel columns.
2. For each column, keep the top point (`py ≥ 128`) and the bottom point (`py ≤ 128`).
3. Plot top, bottom, top, bottom… on alternate columns.

Hence, I would expect to see two lines first deviating from each other, then coming back together to finish the picture.

101 columns × 2 = 202 dots, padded with 19 centre dots each side, fills exactly the 240 columns of one screen. Only the FPU's own `px`/`py` values are used, and no new maths is done in C++.

Video: [`fpu_lemniscate_vbuddy_y_vs_x.mp4`](../../../tests/Video_Evidence/fpu_lemniscate_vbuddy_y_vs_x.mp4)

---

## 4. Checking the shape in Desmos

The 240 (x, y) points from `lemniscate.csv` were plotted in Desmos with the exact curve drawn on top.

![FPU points (red) on the exact lemniscate (blue)](images/fpu_lemniscate_desmos.png)


- Every dot sits on the line. The largest error is about 2 × 10⁻⁶, which is normal FP32 rounding.
- The curve crosses at (0, 0), reaches x = ±1, and peaks at y = ±0.353, as expected.

The same points against t match the two Vbuddy screens from section 3.1:

![x(t) and y(t) against t](images/fpu_lemniscate_xt_yt_desmos.png)


---

## 5. How to run

```
# from the repo root, with the Vbuddy port in tests/tb/fpu/demo/vbuddy.cfg
./tests/tb/fpu/demo/run_lemniscate_y_vs_x.sh   # ∞ (y against x)
./tests/tb/fpu/demo/run_lemniscate.sh          # x(t) and y(t)
# add --no-vbuddy to either to only run the check and write the CSV
```

Press `q` in the terminal to stop.
