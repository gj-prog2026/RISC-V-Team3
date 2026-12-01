# MDU integration into the pipelined CPU

Connecting Ginger's multiply/divide unit (`rtl/mdu/mdu_top.sv`) to the 5-stage pipeline so the CPU runs the RV32M instructions `mul`, `mulh`, `mulhsu`, `mulhu`, `div`, `divu`, `rem` and `remu`. Ginger's MDU files are used as they are and were not changed.

## The problem

The ALU gives its answer in the same cycle, but the MDU doesn't. A multiply takes about 2 cycles and a divide about 16, and the MDU talks through a valid/ready handshake instead of a plain combinational output. The pipeline expects every instruction to leave Execute after one cycle, so something has to sit between the two.

## The design

| Where | Change |
|---|---|
| Decode (`top.sv`) | `MduOp_D` is set when opcode = `0110011` and funct7 = `0000001` (same opcode as R-type, different funct7) |
| `pipe_DE.sv` | carries `MduOp` from Decode to Execute, cleared on flush like the other control signals |
| Execute (`mdu_execute.sv`, new) | adapter between the pipeline and `mdu_top` |
| Execute (`top.sv`) | `ExResult_E = MduOp_E ? MduResult_E : ALUResult_E` goes to `pipe_EM` instead of the ALU result |
| Hazard unit input | `.CacheStall(CacheStall \| MduStall)`, so a busy MDU freezes the pipeline exactly like a cache miss. `hazard_unit.sv` itself is unchanged |

`mdu_execute.sv` does three things.

1. **Send once.** When a mul/div reaches Execute it raises `in_valid` for the MDU. The `issued` flag stops the same instruction being sent twice while the pipeline is frozen.
2. **Hold the pipeline.** `MduStall = MduOp_E && !done`, so every stage waits while the MDU works.
3. **Catch the answer.** When `out_valid` arrives the result is stored in `result_q` and `done` goes high, which drops the stall. The instruction then moves to Memory carrying `result_q` as its result, and from there forwarding and writeback treat it like any ALU result. `issued`/`done` clear when the instruction leaves Execute.

funct3 is passed straight to the MDU as the operation, since Ginger's `mdu_op` encoding matches the RV32M funct3 values.

Stalling the whole pipeline is the simple option. A faster design would let independent instructions keep going during a divide, but that needs scoreboarding and wasn't worth the risk for this project.

## Testing

`tests/asm/mdu.s` is a self-checking program. Each check loads its number into `a0` and branches to `fail` on a wrong result, so a pass ends with `a0 = 0x600D` and a failure leaves the number of the broken check in `a0`.

| Checks | What they test |
|---|---|
| 1–8 | each M instruction once |
| 9–13 | spec special cases: divide by zero (quotient -1, remainder = dividend), unsigned divide by zero, `INT_MIN / -1` overflow (quotient `INT_MIN`, remainder 0) |
| 14–18 | pipeline cases: mul result used by the next instruction (forwarding), two MDU ops back to back, divide that needs the previous mul result, load-use into a mul, storing a mul result, branching on a mul result |

`run_top_tb.sh` now builds the MDU sources and assembles with `-march=rv32im`. `run_top_vbuddy.sh` and `run_f1_vbuddy.sh` got the same change so they still build.

Results with `./tests/run_top_tb.sh`, 14/14 passing.

| Program | No cache (cycles) | With cache (cycles) |
|---|---|---|
| core_selfcheck | 135 | 152 |
| addi_bne | 1276 | 1276 |
| li_add | 7 | 7 |
| lbu_sub | 11 | 24 |
| jal_ret | 28 | 28 |
| pdf | 187447 | 232338 |
| mdu (new) | 279 | 292 |

The existing programs take exactly the same number of cycles as before, so connecting the MDU didn't slow down anything that doesn't use it.

To check the test actually catches mistakes, I broke the design on purpose twice. With the stall removed, and separately with the result mux always choosing the ALU, `mdu` failed at check 1 both times.
