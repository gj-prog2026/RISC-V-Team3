# Result Mux and PC Mux

This section covers the two multiplexers added to the single-cycle RISC-V datapath so it can support `lui`, `auipc` and `jalr`, and how they were tested.

| File | Description |
|---|---|
| `rtl/resultmux.sv` | Selects the value written back to the register file |
| `rtl/PCmux.sv` | Selects the next value of the program counter |
| `tb/tb_resultmux.cpp` | Verilator C++ testbench for the result mux |
| `tb/tb_pcmux.cpp` | Verilator C++ testbench for the PC mux |

---

## Result Mux

The original datapath used a 3-input mux (`ALUResult`, `ReadData`, `PCPlus4`) with a 2-bit `ResultSrc`. Two new inputs were added, so `ResultSrc` grows to 3 bits.

| `resultsrc` | `result` | Used by |
|---|---|---|
| `000` | `aluresult` | R-type, I-type ALU instructions |
| `001` | `readdata` | `lw` |
| `010` | `pcplus4` | `jal`, `jalr` (return address into `rd`) |
| `011` | `immext` | `lui` |
| `100` | `pctarget` | `auipc` |
| `101`–`111` | `0` | unused |

### Design decision: `auipc` through the result mux

There were two ways to implement `auipc` (`rd = PC + (imm << 12)`):

1. **Feed `PCTarget` into the result mux** (chosen)
2. Add a mux on ALU input `SrcA` to select `PC`, and let the ALU compute `PC + ImmExt`

The datapath already has a dedicated adder computing `PCTarget = PC + ImmExt`. When the Extend unit produces a U-type immediate, `PCTarget` is exactly the `auipc` result, so routing it to the result mux reuses existing hardware. Option 2 would need a new control signal (`ALUSrcA`) and would put an extra mux in front of the ALU, adding delay to every instruction that uses the ALU.

`lui` simply writes `ImmExt` (already `{imm[31:12], 12'b0}`) to the register file.

The `default` case outputs `0`, so `result` is assigned on every path (no inferred latch) and an invalid select never writes `X` into the register file in simulation.

---

## PC Mux

`PCSrc` grows from 1 bit to 2 bits to add a third source for `jalr`.

| `pcsrc` | `pcnext` | When |
|---|---|---|
| `00` | `pcplus4` | normal sequential execution |
| `01` | `pctarget` | `jal`, or a taken branch |
| `10` | `{aluresult[31:1], 1'b0}` | `jalr` |
| `11` | `pcplus4` | unused (safe default) |

For `jalr`, the ALU computes `rs1 + imm`, and the RISC-V spec requires bit 0 of the target to be cleared. This is done inside the mux, so the datapath can pass in `aluresult` directly with no extra gate. Because bit 0 of `aluresult` is deliberately discarded, Verilator's `UNUSEDSIGNAL` lint warning is disabled for that port.

The unused code `11` falls back to `PC + 4`, so a bad control value continues to the next instruction rather than jumping to address 0.

---

## Testing

Both muxes are purely combinational, so the testbenches set the inputs, call `eval()` and check the output. No clock is needed.

Every input is given a distinct value (e.g. `0xAAAA0001`, `0xBBBB0002`) so that selecting the wrong input is immediately visible.

### Result mux test cases
- Each select code `000`–`100` routes the correct input to `result`
- `ImmExt = 0x12345000` corresponds to `lui x5, 0x12345`
- `PCTarget = 0x00002000` corresponds to `auipc` at `PC = 0x1000` with `imm = 1`
- Unused codes `101`–`111` output `0`

### PC mux test cases
- `00` selects `PCPlus4`, `01` selects `PCTarget`
- `jalr` with an odd target `0x1235` gives `0x1234` (bit 0 cleared)
- `jalr` with an even target `0x3000` is unchanged
- `jalr` with `0xFFFFFFFF` gives `0xFFFFFFFE`
- Unused code `11` falls back to `PCPlus4`

### Results

**Result mux:** all 8 select codes pass.

![Result mux testbench output](images/resultmux_tb_pass.png)

**PC mux:** all 6 tests pass.

![PC mux testbench output](images/pcmux_tb_pass.png)

---

## How to Run

From the repo root:

```bash
# Result mux
rm -rf obj_dir/resultmux && mkdir -p obj_dir/resultmux
verilator -Wall -Wno-fatal --cc rtl/resultmux.sv --exe $PWD/tb/tb_resultmux.cpp --Mdir obj_dir/resultmux
make -C obj_dir/resultmux -f Vresultmux.mk Vresultmux
./obj_dir/resultmux/Vresultmux

# PC mux
rm -rf obj_dir/pcmux && mkdir -p obj_dir/pcmux
verilator -Wall -Wno-fatal --cc rtl/PCmux.sv --exe $PWD/tb/tb_pcmux.cpp --Mdir obj_dir/pcmux
make -C obj_dir/pcmux -f VPCmux.mk VPCmux
./obj_dir/pcmux/VPCmux
```

> **macOS with Verilator from conda:** if the build fails with `'std' is not a class, namespace, or enumeration`, add `CXX=/usr/bin/clang++ LINK=/usr/bin/clang++` to the end of each `make` line to use Apple's compiler instead of the conda one.

---

## Integration Notes

To connect these into the full datapath:

- `ResultSrc` must be widened to `[2:0]` everywhere: control unit output, datapath input and top-level wire. If any of them is still `[1:0]`, the top bit is silently dropped and `lui`/`auipc` select the wrong input.
- `PCSrc` must be widened to `[1:0]` in the same way.
- The main decoder must drive the new codes: `lui` → `ResultSrc = 011`, `auipc` → `ResultSrc = 100`, `jalr` → `ResultSrc = 010`, `PCSrc = 10`.
- `PCSrc` logic: `10` if `jalr`; else `01` if `jal` or a taken branch; else `00`.