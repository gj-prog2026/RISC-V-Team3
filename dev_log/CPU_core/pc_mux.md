# PC Mux Development Log (Bertha)

The PC mux picks the next PC. It grew from 2 to 3 inputs so the datapath can do `jalr`.

| Stage | Summary |
|-------|---------|
| [1](#stage-1-adding-jalr) | Widened `PCSrc` to 2 bits and added a `jalr` input with bit 0 cleared inside the mux |
| [2](#stage-2-testing) | 6 checks, all pass |

## Stage 1: Adding `jalr`

`jal` and branches jump to `PC + imm`, but `jalr` jumps to `rs1 + imm`, which comes from the ALU. So `PCSrc` went from 1 to 2 bits (`rtl/pc_mux.sv`):

| `pcsrc` | `pcnext` | When |
|---|---|---|
| `00` | `pcplus4` | normal |
| `01` | `pctarget` | `jal`, taken branch |
| `10` | `{aluresult[31:1], 1'b0}` | `jalr` |
| `11` | `pcplus4` | unused |

- **Bit 0 is cleared in the mux**, as the spec requires for `jalr`, so the ALU result goes in directly.
- **The unused code falls back to PC+4**, so a bad control value runs the next instruction instead of jumping to 0.

## Stage 2: Testing

```bash
verilator -Wall -Wno-fatal --cc rtl/pc_mux.sv --prefix VPCmux --exe $PWD/tests/tb/pc_mux_tb.cpp --build --Mdir obj_dir/pcmux -o VPCmux
./obj_dir/pcmux/VPCmux
```

![PC mux testbench passing](components/fetch/pcmux_tb_pass.png)

**Test summary:**

- Each `pcsrc` code picks the right next PC: PC+4, the branch / `jal` target, or the `jalr` target.
- The `jalr` target always has bit 0 cleared (`0x1235` → `0x1234`, `0xFFFFFFFF` → `0xFFFFFFFE`).
- The unused code falls back to PC+4.
