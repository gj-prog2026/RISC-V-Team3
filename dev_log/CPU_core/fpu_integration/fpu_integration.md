# FPU integration into the pipelined CPU (non-blocking)

Connecting floating point unit (`rtl/fpu/fpu_top.sv`) and FP register file (`rtl/fp_regfile.sv`) to the 5-stage pipeline, so the CPU runs RV32F. The FPU itself is unchanged. The only change to Ginger's files is a second write port on `fp_regfile.sv`, which her section 10 lists as one of the two options.

Supported instructions: `flw`, `fsw`, `fadd/fsub/fmul/fdiv/fsqrt.s`, `fmadd/fmsub/fnmsub/fnmadd.s`, `fsgnj/fsgnjn/fsgnjx.s`, `fmin/fmax.s`, `feq/flt/fle.s`, `fclass.s`, `fcvt.w(u).s`, `fcvt.s.w(u)`, `fmv.x.w`, `fmv.w.x`, and the CSR instructions for `fflags`, `frm` and `fcsr`.

## Non-blocking

Unlike the MDU (which stalls the pipeline), the FPU runs **alongside** the pipeline

1. An FP instruction is sent to the FPU from Execute, with `tag = {x/f destination, rd}`. It then carries on down the pipeline without writing anything, and later instructions keep running.
2. When a result comes out, `tag_o` says where it goes, and it's written straight into the register file through a **second write port** (added to both `regfile.sv` and `fp_regfile.sv`). Because the port is always free, `out_ready_i` is tied to 1 and never depends on `in_ready_o`.
3. A **scoreboard** keeps one "pending" bit per register (32 for f, 32 for x). The bit is set on the input handshake and cleared on the output handshake, by tag. The instruction in Decode stalls (like a load-use: stall F and D, bubble into E) if it:
   - **RAW** reads a pending register,
   - **WAW** writes a pending register, so a late FPU result can't overwrite a newer value and tags stay unique,
   - is a **CSR instruction** while anything is still in the FPU, so `fflags` is final before it's read or written.

   The FP instruction currently in Execute counts as pending too, because its bit is only set once the FPU accepts it.
4. **Issue stall.** If the unit an instruction needs is busy (`in_ready_o = 0`, for example a second `fdiv` while the first runs), Execute waits until it can be accepted. Other units can still accept ops in parallel.
5. **Flush.** `flush_i` is tied to 0. Ops are only sent from Execute, and branches are resolved in Execute, so a wrong-path FP instruction is always cleared in Fetch or Decode before it reaches the FPU. Check 9 of `fpu_nonblock.s` tests this.
6. `fflags`. The `status_o` of every output handshake is ORed into `fflags`.

## Files

| File | New / changed | Job |
|---|---|---|
| `fp_decode.sv` | new | decodes the F instructions next to `control_unit`. `flw`/`fsw` are passed to `control_unit` as `lw`/`sw`, so they reuse the normal address and memory path |
| `pipe_fp_DE.sv` | new | D→E register for the FP values, `rs3` and FP control |
| `pipe_fp_bit.sv` | new | carries `FRegWrite` (for `flw` / `fmv.w.x`) into Memory and Writeback |
| `fpu_execute.sv` | new | sends ops to `fpu_top`, holds the scoreboard, drives the second write port and the flags |
| `fp_hazard.sv` | new | f register forwarding, FP load-use, and the RAW / WAW / CSR scoreboard stalls |
| `fp_csr.sv` | new | `fflags` (0x001), `frm` (0x002), `fcsr` (0x003). `rm = 111` uses `frm`, so the FPU never sees `DYN` |
| `top.sv` | changed | wiring, plus the pipeline write enables, which are off for FPU ops since the FPU writes those itself |
| `hazard_unit.sv` | changed | one new input, `FpDecodeStall`, ORed into `load_use`. It also gets the remapped opcode, so `flw`/`fsw` get the `lw`/`sw` load-use check |
| `regfile.sv`, `fp_regfile.sv` | changed | second write port for FPU results |

`f0` is a normal register (it isn't wired to zero like `x0`), so there's no `!= 0` check on the f side. An FPU result with destination `x0` sets no pending bit and isn't written.

## Testing

Four self-checking programs (split because `instr_mem` holds 512 bytes). `a0 = 0x600D` means pass, and otherwise `a0` holds the failed check's number. All expected values were worked out in IEEE-754 single precision (numpy `float32`).

| Program | Checks | What they test |
|---|---|---|
| `fpu_arith.s` | 1–15 | `fmv` both ways, add, sub, mul, div (1/3), sqrt(2), the four fused multiply-adds, sign injection, min, max |
| `fpu_cvt.s` | 16–25 | `feq/flt/fle`, `fclass`, all four conversions, RTZ / RNE / RDN rounding |
| `fpu_csr_mem.s` | 26–34 | NX, DZ (+inf), NV (canonical NaN), `frm` dynamic rounding, `fsrm`, `frcsr`, `fsw`/`flw`, load-use on f registers and on `rs3`, integer load into `fcvt.s.w`, FP result stored straight away, dependent FP chain into a branch |
| `fpu_nonblock.s` | 1–10 | independent integer work during a divide, out-of-order completion, WAW between two FPU ops, WAW between an FPU op and a pipeline write, x results through the second port (RAW, WAW, `x0`), the same unit used twice in a row, `frflags` waiting for a running divide, `fsw` of a pending register, a wrong-path FP op after a taken branch, and a mixed FPU / integer chain |

`./tests/run_top_tb.sh` gives **22/22 passing**.

| Program | No cache | With cache |
|---|---|---|
| core_selfcheck | 135 | 152 |
| addi_bne | 1276 | 1276 |
| li_add | 7 | 7 |
| lbu_sub | 11 | 24 |
| jal_ret | 28 | 28 |
| pdf | 187447 | 232338 |
| mdu | 279 | 292 |
| fpu_arith | 171 | 171 |
| fpu_cvt | 94 | 94 |
| fpu_csr_mem | 157 | 172 |
| fpu_nonblock | 253 | 264 |

Non-integer programs take exactly as many cycles as before. `fp_regfile` testbench still passes 8/8 with the extra port.

**Blocking vs non-blocking.** I built a blocking version first (the pipeline waits for every FP op), then replaced it. On the same programs:

| Program | Blocking | Non-blocking |
|---|---|---|
| fpu_cvt | 101 | 94 |
| fpu_csr_mem | 161 | 157 |
| fpu_nonblock | 289 | 253 (12% fewer) |

The gain is small in these tests because almost every FP result is used immediately, to check it. It grows with real code that has more independent work between an FP op and its use.

**Breaking it on purpose.** Each scoreboard piece was switched off in turn, and each break was caught.

| Broken on purpose | First failure |
|---|---|
| no f register RAW check | every FPU program |
| no x register RAW check | `fpu_cvt` 17, `fpu_csr_mem` 29, `fpu_nonblock` 5 |
| no WAW check | `fpu_nonblock` 4 (only the new program catches this) |
| scoreboard ignores the op still in Execute | every FPU program |
| CSR doesn't wait for the FPU | `fpu_csr_mem` 26, `fpu_nonblock` 7 |
| no issue stall when the unit is busy | `fpu_nonblock` 6 (only the new program catches this) |
