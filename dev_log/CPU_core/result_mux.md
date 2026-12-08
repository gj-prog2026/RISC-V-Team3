# Result Mux Development Log (Bertha)

The result mux picks the value written back to the register file. It started with 5 inputs and was cut to 3 by sending `lui` and `auipc` through the ALU.

| Stage | Summary |
|-------|---------|
| [1](#stage-1-first-version-5-inputs) | 5-input mux with a 3-bit `ResultSrc`; all 8 codes pass |
| [2](#stage-2-cut-to-3-inputs) | `lui` / `auipc` go through the ALU, so the mux is 3 inputs; testbench updated, 6/6 pass |

## Stage 1: First version, 5 inputs

The first version had one input per source: ALU result, load data, PC+4, `ImmExt` for `lui` and `PCTarget` for `auipc`.

![Result mux testbench passing (5-input version)](components/writeback/resultmux_tb_pass.png)

**Test summary:**

- Each of the 5 select codes writes the right source back to the register file.
- The 3 unused codes give 0.

## Stage 2: Cut to 3 inputs

The 5-input version meant carrying `ImmExt` and `PCTarget` down the pipeline just for two instructions. Instead, `lui` and `auipc` now go through the ALU: `lui` computes `0 + ImmExt` and `auipc` computes `PC + ImmExt`, using the `ALUSrcA` mux. Their result is in `ALUResult` like any ALU instruction, so normal forwarding covers it and `ResultSrc` only needs 2 bits.

| `ResultSrc` | `result` | Used by |
|---|---|---|
| `00` | `ALUResult` | ALU instructions, `lui`, `auipc` |
| `01` | `LoadData` | loads |
| `10` | `PCPlus4` | `jal`, `jalr` |
| `11` | `0` | unused |

**Error: the testbench still tested the 5-input version**, so it no longer built. Updated it to the 4 codes above plus `lui` and `auipc` arriving on `ALUResult`.

```bash
bash tests/tb/run_resultmux_tb.sh
```

![Result mux testbench passing (3-input version)](components/writeback/resultmux_3input_tb_pass.png)

**Test summary:**

- Each select code writes the right source back: ALU result, load data or PC+4.
- The unused code gives 0.
- `lui` and `auipc` results come through the ALU result path.
