# Result Mux

This section covers the result mux in the RISC-V datapath, which selects the value written back to the register file, and how it was tested.

| File | Description |
|---|---|
| `rtl/resultmux.sv` | Selects the value written back to the register file |
| `tb/tb_resultmux.cpp` | Verilator C++ testbench for the result mux |

---

## Result Mux

The result mux is a 3-input mux (`ALUResult`, `LoadData`, `PCPlus4`) with a 2-bit `ResultSrc`.

| `ResultSrc` | `result` | Used by |
|---|---|---|
| `00` | `ALUResult` | R-type, I-type ALU instructions, `lui`, `auipc` |
| `01` | `LoadData` | loads (already aligned and extended by the LSU) |
| `10` | `PCPlus4` | `jal`, `jalr` (return address into `rd`) |
| `11` | `0` | unused |

### Design decision: `lui` and `auipc` through the ALU

An earlier version used a 5-input mux with a 3-bit `ResultSrc`, where `lui` selected `ImmExt` (`011`) and `auipc` selected `PCTarget` (`100`). This was cut back to 3 inputs, and `lui` / `auipc` now go through the ALU using the `ALUSrcA` mux in Execute:

| Instruction | `ALUSrcA` | ALU computes | `ResultSrc` |
|---|---|---|---|
| `lui` | `10` (`0`) | `0 + ImmExt` | `00` |
| `auipc` | `01` (`PC`) | `PC + ImmExt` | `00` |

In the pipelined core, the 5-input design would need `ImmExt` and `PCTarget` carried through the `E/M` and `M/W` pipeline registers only for these two instructions. Going through the ALU puts the `lui` / `auipc` result in `ALUResult` like any other ALU instruction, so the normal forwarding path already covers it, and `ResultSrc` only needs 2 bits. The cost is one more mux in front of the ALU. See the CPU core dev log (Stage 2: Result mux design choice) for the full comparison.

`lui` writes `0 + ImmExt`, where `ImmExt` is already `{imm[31:12], 12'b0}`.

The `default` case (`11`) outputs `0`, so `result` is assigned on every path (no inferred latch) and an invalid select never writes `X` into the register file in simulation.

---

## Testing

The mux is purely combinational, so the testbench sets the inputs, calls `eval()` and checks the output. No clock is needed.

Every input is given a distinct value (e.g. `0xAAAA0001`, `0xBBBB0002`) so that selecting the wrong input is immediately visible.

### Test cases
- Each select code `00`–`10` routes the correct input to `result`
- `ALUResult = 0x12345000` corresponds to `lui x5, 0x12345` (ALU computes `0 + ImmExt`)
- `ALUResult = 0x00002000` corresponds to `auipc` at `PC = 0x1000` with `imm = 1` (ALU computes `PC + ImmExt`)
- Unused code `11` outputs `0`

### Results

All 4 select codes pass, plus the `lui` / `auipc` cases.

![Result mux testbench output](../../images/resultmux_tb_pass.png)

---

## How to Run

From the repo root:

```bash
rm -rf obj_dir/resultmux && mkdir -p obj_dir/resultmux
verilator -Wall -Wno-fatal --cc rtl/resultmux.sv --exe $PWD/tb/tb_resultmux.cpp --Mdir obj_dir/resultmux
make -C obj_dir/resultmux -f Vresultmux.mk Vresultmux
./obj_dir/resultmux/Vresultmux
```

> **macOS with Verilator from conda:** if the build fails with `'std' is not a class, namespace, or enumeration`, add `CXX=/usr/bin/clang++ LINK=/usr/bin/clang++` to the end of the `make` line to use Apple's compiler instead of the conda one.

---

## Integration Notes

To connect this into the full datapath:

- `ResultSrc` is `[1:0]` everywhere: control unit output, pipeline registers (`D/E` → `E/M` → `M/W`) and the top-level wire.
- The main decoder drives: R-type / I-type ALU / `lui` / `auipc` → `ResultSrc = 00`, loads → `01`, `jal` / `jalr` → `10`.
- `lui` and `auipc` also need `ALUSrcA = 10` and `ALUSrcA = 01` respectively, with `ALUSrcB = 1` (`ImmExt`) and `ImmSrc = 100` (U-type).
