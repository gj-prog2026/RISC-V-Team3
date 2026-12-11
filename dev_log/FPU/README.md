# FPU development log

Development log for our RV32F FPU (single-precision only). The FPU was built and verified as a standalone unit first, then synthesised in Quartus for the DE10-Lite. Read the stages in order:

| Stage | Unit | What it covers |
|---|---|---|
| [1](stage1_planning/README.md) | Planning | FP32 format, how the FPU is split into units, what stays in the core (FP register file, `fflags`/`frm`/`fcsr`, hazards), port list |
| [2](stage2_fma/README.md) | FMA | 5-stage pipelined fused multiply-add (`fmadd`/`fmsub`/`fnmadd`/`fnmsub`, `fadd`, `fsub`, `fmul`) |
| [3](stage3_divsqrt/README.md) | Div/Sqrt | Multicycle radix-2 loop for `fdiv.s` and `fsqrt.s` |
| [4](stage4_noncomp/README.md) | Noncomp | Single-cycle sign injection, min/max, compare and classify |
| [5](stage5_conv/README.md) | Conversion | 2-stage I2F and F2I lanes (`fcvt.s.w[u]`, `fcvt.w[u].s`) |
| [6](stage6_arbiter+top/README.md) | Arbiter and top | Dispatch, round-robin output arbiter, `fpu_top`, flush, FP register file |
| [7](stage7_quartus_analysis/README.md) | Quartus | Synthesis of `fpu_top` on its own: resource use and DSP mapping |
| [8](stage8_demo/stage8_demo.md) | Demo | Lemniscate on Vbuddy: FPU running a real program on the CPU |

The unit pages (stages 2–5) each have a drawing of the unit's structure, a block-by-block explanation, a file map and the testbench results.
