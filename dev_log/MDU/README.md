# MDU development log

Development log for our RV32M multiply/divide unit (MDU), covering all eight instructions: `mul`, `mulh`, `mulhsu`, `mulhu`, `div`, `divu`, `rem` and `remu`. The divider and multiplier were built and verified on their own first, then put behind one interface (`mdu_top`), and finally connected to the pipeline. Read the stages in order:

| Stage | Unit | What it covers |
|---|---|---|
| [1](stage1_divider/README.md) | Divider | Iterative non-restoring divide, 2 quotient bits per cycle, RISC-V divide-by-zero and overflow rules, early out |
| [2](stage2_multiplier/README.md) | Multiplier | 2-stage pipelined multiplier: operands widened to 33 bits so one signed multiply covers all four `mul*` ops |
| [3](stage3_top/README.md) | MDU top | Decode, routing to the right unit, output arbitration, out-of-order results and tags |
| [Integration](../CPU_core/mdu_integration/mdu_integration.md) | Core | `mdu_execute.sv`: holding the pipeline in Execute while the MDU works, and the self-checking `mdu.s` program |

## At a glance

| | Divider | Multiplier |
|---|---|---|
| Instructions | `div`, `divu`, `rem`, `remu` | `mul`, `mulh`, `mulhsu`, `mulhu` |
| Structure | Iterative FSM (`IDLE`/`ITER`/`POST`/`DONE`), `UNROLL = 2` | 2 pipeline registers (S1, S2) around one 33 × 33 signed multiply |
| Latency | 18 cycles from the handshake to `out_valid_o` (1 on an early out) | 2 cycles |
| Throughput | One operation at a time | One operation per cycle |
| Testbenches | `div_top` (13 tests), `div_special_case` (6) | `mul_top` (8) |

`mdu_top` has 7 tests of its own. All testbenches use GoogleTest and Verilator and compare against a reference model written in host C++.

## How the pieces fit

Both units use the same valid/ready handshake and carry a 5-bit tag with each operation. `mdu_top` decodes `funct3`, sends the operation to the divider or multiplier, and gives the multiplier priority if both have a result in the same cycle. Because the multiplier is much faster, a later `mul` can finish before an earlier `div`, so results are matched by `tag_o`, not by order.

## Known limitations

- **Starvation:** with a multiply every cycle, a finished divide could wait indefinitely for the output port. Accepted for now because divides are rare (stage 3, section 5).
- **In-order issue:** one slow divide holds up any multiplies behind it, even though the multiplier is free (stage 3, section 9).
- **The core uses the MDU one operation at a time.** `mdu_execute.sv` stalls the whole pipeline until the result arrives, so tags, `flush_i` and out-of-order completion are not used by the core. They are only exercised by the `mdu_top` testbench. See the integration page for why.

## How to run

```bash
cd tests/tb/mdu
./verify_mdu_top.sh
cd div && ./verify_div_top.sh && ./verify_div_special_case.sh
cd ../mul && ./verify_mul_top.sh
```

The self-checking program `tests/asm/mdu.s` runs on the full core with `./tests/run_top_tb.sh`; a pass ends with `a0 = 0x600D`.

## Where the files are

| Path | Contents |
|---|---|
| `rtl/mdu/` | `mdu_top.sv`, plus `div/`, `mul/` and `common/` (`mdu_pkg.sv`, `mdu_decode.sv`) |
| `rtl/mdu_execute.sv` | Adapter between the pipeline's Execute stage and `mdu_top` |
| `tests/tb/mdu/` | Testbenches and `verify_*.sh` scripts |
| `tests/asm/mdu.s` | Self-checking RV32M program for the whole core |
