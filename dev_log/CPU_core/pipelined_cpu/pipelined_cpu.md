# Pipelined CPU

[← Back to CPU core log](pipelined_cpu_design_stage.md) · [Next: pipelined CPU with cache →](../pipelined_cpu_with_cache/pipelined_cpu_with_cache.md)

This log covers the 5-stage RV32I pipeline (Fetch → Decode → Execute → Memory → Writeback) with the hazard unit and **no cache**: the Memory stage is a plain data memory (`data_mem`) that never stalls. The planning, the standalone modules and the design choices behind them are in the [CPU core log](pipelined_cpu_design_stage.md). This page is about putting them together into one working core and testing it.

`rtl/top.sv` builds this version when `DATA_CACHE = 0`. The default, `DATA_CACHE = 1`, is the [version with the cache](../pipelined_cpu_with_cache/pipelined_cpu_with_cache.md).

| Section | Summary |
|---|---|
| [1](#1-top-level-structure) | Module list and how `top.sv` is laid out |
| [2](#2-stage-by-stage-wiring) | What each stage connects to |
| [3](#3-pipeline-registers) | `pipe_FD`, `pipe_DE`, `pipe_EM`, `pipe_MW`, each with `en` and `clr` |
| [4](#4-hazard-handling) | Forwarding, load-use stall, branch/jump flush |
| [5](#5-design-decisions) | Decisions made while integrating |
| [6](#6-testing) | Self-checking program, results, and checking that the test catches bugs |
| [7](#7-how-to-run) | Running the tests |
| [8](#8-open-issues) | What still needs doing |

---

## 1. Top-level structure

<a href="../images/full_pipelined_processor_without_hazard_unit.JPG"><img src="../images/full_pipelined_processor_without_hazard_unit.JPG" alt="Full pipelined processor" width="100%"></a>

*The planning diagram (from the [CPU core log](pipelined_cpu_design_stage.md#stage-1-planning-the-pipeline)). The integrated version adds the forwarding muxes and the hazard unit. The store unit, `data_mem` and load extend in the diagram are one module, `data_mem.sv`, which uses the LSU to do the store unit's and load extend's jobs.*

`top` has `clk`, `rst`, a `trigger` input and an `a0` output (register `x10`, for the testbench and Vbuddy).
`trigger` is required by the official testbench and is meant to start the F1 sequence, but it isn't used inside the CPU yet, because `f1.s` starts automatically. Everything else is internal.

| Stage | Module (instance) | File |
|---|---|---|
| F | `ifu` (`ifu`): `pc_counter` + `pc_mux` + `instr_mem` | `rtl/ifu.sv`, `rtl/pc_counter.sv`, `rtl/pc_mux.sv`, `rtl/instr_mem.sv` |
| F/D | `pipe_FD` (`reg_FD`) | `rtl/pipe_FD.sv` |
| D | `control_unit` (`cu`), `regfile` (`rf`), `sign_extend` (`se`) | `rtl/control_unit.sv`, `rtl/regfile.sv`, `rtl/sign_extend.sv` |
| D/E | `pipe_DE` (`reg_DE`) | `rtl/pipe_DE.sv` |
| E | `fwdmux` × 2 (`fwdA`, `fwdB`), `srcAmux`, `srcBmux`, `alu`, `branch_logic` (`bl`), `PCTarget` adder | `rtl/fwdmux.sv`, `rtl/srcAmux.sv`, `rtl/srcBmux.sv`, `rtl/alu.sv`, `rtl/branch_logic.sv` |
| E/M | `pipe_EM` (`reg_EM`) | `rtl/pipe_EM.sv` |
| M | `data_mem` (`g_no_cache.dmem`): LSU + 128 KB RAM | `rtl/data_mem.sv` (uses `rtl/Cache/twoway4/tw4_lsu.sv`) |
| M/W | `pipe_MW` (`reg_MW`) | `rtl/pipe_MW.sv` |
| W | `resultmux` (`rmux`) | `rtl/resultmux.sv` |
| — | `hazard_unit` (`hu`) | `rtl/hazard_unit.sv` |

Signals in `top.sv` are declared in groups by stage (`//Fetch`, `//Decode`, …, `//Hazards`) and keep the `_F` / `_D` / `_E` / `_M` / `_W` suffix. Module ports don't have a suffix (see [Naming the ports](pipelined_cpu_design_stage.md#naming-the-ports)).

---

## 2. Stage-by-stage wiring

### Fetch

- `ifu` holds the PC register (`pc_counter`), the PC mux and the instruction memory.
- The PC resets to `0xBFC0_0000`. `instr_mem` is a 512-byte ROM addressed with `PC[8:0]`, so the reset PC reads byte 0 of the ROM. It loads `tests/test_instr_bytes.mem` (one byte per line) at the start of simulation.
- `pc_counter` gets `StallF = Stall_F` from the hazard unit. The hazard unit also takes the cache's `CacheStall`, which is always `0` in this version.
- The next PC comes from Execute: `PCSrc_E` selects `PCPlus4_F` (`00`), `PCTarget_E` (`01`) or the `jalr` target (`10`). `ALUResult_E` goes into `ifu`, and `pc_counter` clears bit 0 before it reaches the mux.

### Decode

- `control_unit` takes `Instr_D[6:0]`, `Instr_D[14:12]` and `Instr_D[30]`.
- `regfile` reads `Instr_D[19:15]` and `Instr_D[24:20]`, and is written from Writeback (`Rd_W`, `Result_W`, `RegWrite_W`). It writes on the **falling edge**, so an instruction in Decode reads a value written back in the same cycle without a separate bypass.
- `sign_extend` takes `Instr_D[31:7]` and `ImmSrc_D`.
- `Rd_D`, `Rs1_D`, `Rs2_D` and `funct3_D` are not separate wires. They are sliced from `Instr_D` straight into `pipe_DE`.

### Execute

- `RD1_E` / `RD2_E` go through the **forwarding muxes** first (`FwdA_E`, `FwdB_E`), then the `ALUSrcA` / `ALUSrcB` muxes:

  | `Forward` | Value |
  |---|---|
  | `00` | `RD_E` (from the register file) |
  | `01` | `Result_W` |
  | `10` | `ALUResult_M` |

- `SrcA_E` is `FwdA_E`, `PC_E` (`auipc`) or `0` (`lui`). `SrcB_E` is `FwdB_E` or `ImmExt_E`.
- `FwdB_E` (not `RD2_E`) goes to `pipe_EM` as the store data, so a forwarded value is also stored correctly.
- `branch_logic` uses the ALU flags and `funct3_E` to drive `PCSrc_E`. `PCTarget_E = PC_E + ImmExt_E` is a plain `assign` in `top.sv`.

### Memory

`data_mem` has the same ports as `tw4_cache_top`, so `top.sv` connects both the same way:

| Port | Connected to |
|---|---|
| `ALUResult` | `ALUResult_M` |
| `WriteData` | `WriteData_M` |
| `funct3` | `funct3_M` |
| `MemRead` | `ResultSrc_M == 2'b01` |
| `MemWrite` | `MemWrite_M` |
| `LoadData` | `ReadData_M` |
| `Stall` | `CacheStall` (always `0`) |

Inside, `tw4_lsu` makes `ByteEn` and lines up `StoreData` for stores, and shifts and sign/zero-extends the word for loads. The RAM is 128 KB (`Addr[16:2]` picks the word, the same size as `tw4_main_memory`). Reads are combinational and writes happen on the rising edge, so a load or store always finishes in one cycle.

The RAM can be filled at the start of simulation with `+flash=<file>` on the command line (read with `$readmemh`). `run_top_tb.sh` uses this to load the `pdf` data at `0x10000` (see [Results](#results)).

### Writeback

- `resultmux` has 3 inputs with a 2-bit `ResultSrc_W`: `ALUResult_W` (`00`), `ReadData_W` (`01`) and `PCPlus4_W` (`10`), as chosen in the [result mux design choice](pipelined_cpu_design_stage.md#stage-2-result-mux-design-choice).
- `Result_W` goes to the register file and back to the forwarding muxes.

---

## 3. Pipeline registers

All four registers have the same shape: `clk`, `rst`, `en` (0 = hold) and `clr` (1 = clear to a NOP), with `rst || clr` checked first. Clearing sets every field to `0`, which turns off `RegWrite`, `MemWrite`, `Branch`, `Jump` and `Jalr`, so a cleared stage does nothing.

| Register | Carries | `en` | `clr` |
|---|---|---|---|
| `pipe_FD` | `Instr`, `PC`, `PCPlus4` | `~Stall_D` | `Flush_D` |
| `pipe_DE` | `RD1`, `RD2`, `PC`, `ImmExt`, `PCPlus4`, `Rd`, `Rs1`, `Rs2`, `funct3` + all control | `~Stall_E` | `Flush_E` |
| `pipe_EM` | `ALUResult`, `WriteData`, `PCPlus4`, `Rd`, `funct3`, `RegWrite`, `ResultSrc`, `MemWrite` | `~Stall_M` | `0` |
| `pipe_MW` | `ALUResult`, `ReadData`, `PCPlus4`, `Rd`, `RegWrite`, `ResultSrc` | `~Stall_W` | `0` |

Every `en` and `clr` comes from the hazard unit, so `top.sv` only connects them. With no cache, `CacheStall = 0`, so `Stall_E`, `Stall_M` and `Stall_W` are always `0` and only `Stall_D`, `Flush_D` and `Flush_E` matter in this version.

`funct3` stops at `pipe_EM` because the LSU in Memory is the last thing that needs it. `PCTarget` and `ImmExt` stop at Execute (see [result mux design choice](pipelined_cpu_design_stage.md#stage-2-result-mux-design-choice)).

---

## 4. Hazard handling

Full details are in the [hazard unit log](../../Hazard_unit/Hazard_Unit_Log.md). In short:

- **Forwarding:** `Rs1_E` / `Rs2_E` are compared with `Rd_M` (if `RegWrite_M`) and then `Rd_W` (if `RegWrite_W`). Memory has priority because it holds the newer value. `x0` is never forwarded.
- **Load-use stall:** if the instruction in Execute is a load (`ResultSrc_E == 01`) and the instruction in Decode reads its `rd`, then `Stall_F` and `Stall_D` hold the PC and `pipe_FD`, and `Flush_E` puts a bubble into Execute. The opcode is decoded to check whether Decode actually reads `rs1` / `rs2`, so for example a `lui` that happens to have matching bits in its immediate doesn't stall.
- **Branch / jump flush:** if `PCSrc_E` is `01` or `10`, `Flush_D` and `Flush_E` clear the two wrong-path instructions. A redirect cancels a load-use stall (`Stall_F = load_use && !redirect`), because the instruction that would stall is on the wrong path anyway.

Branches and jumps are resolved in Execute, so a taken branch or jump costs 2 cycles, and a load followed straight away by an instruction that uses it costs 1 cycle.

---

## 5. Design decisions

- **One `top.sv` with a `DATA_CACHE` parameter** instead of a second top-level file. The no-cache and cache versions differ only in the Memory stage, so a `generate` picks `data_mem` or `tw4_cache_top` and everything else is shared. A fix to the rest of the core then applies to both versions.
- **`data_mem` has the same ports as the caches.** It even has `rst` and `MemRead`, which it doesn't need, so it can be swapped for any cache without changing `top.sv`.
- **`data_mem` reuses `tw4_lsu`** instead of a separate store unit and load extend. The load/store logic was already tested in the cache work, and it means the no-cache and cache versions handle bytes and halfwords in exactly the same way.
- **The cache's `MemRead` comes from `ResultSrc_M` instead of a new control signal.** Only loads use `ResultSrc = 01`, so `ResultSrc_M == 2'b01` is exactly "this is a load". This saves a control signal and a flip-flop in both `pipe_DE` and `pipe_EM`. If a new instruction type ever uses `ResultSrc = 01`, a real `MemRead` will be needed.
- **Register file writes on the falling edge** instead of an internal bypass. The write happens halfway through the cycle, so the read in Decode sees it in the second half. This removes one forwarding case (Writeback → Decode) from the hazard unit.
- **Store data is taken after forwarding** (`FwdB_E` → `WriteData_E`). Using `RD2_E` would store a stale value when the store depends on the previous instruction.

---

## 6. Testing

### Testbench

`tests/tb/top_tb.cpp` resets the core, then clocks it until `a0` equals the expected value (passed on the command line) or a cycle limit is reached. `tests/run_top_tb.sh` assembles each program in `tests/asm/`, writes it to `tests/test_instr_bytes.mem`, and runs it with `DATA_CACHE = 0` and then `DATA_CACHE = 1`.

### Self-checking program (`tests/asm/core_selfcheck.s`)

Each check compares a register with the expected value and, if it's wrong, jumps to `fail` with `a0` = the test number. If every check passes, `a0 = 0x600D` at the end. Most checks use a result in the very next instruction, so they go through the forwarding paths and not the register file.

| Tests | What is checked |
|---|---|
| 1 – 2 | Forwarding from Memory, from Writeback, and both in one instruction |
| 3 | Two writes to the same register in a row: the newer one is forwarded |
| 4 | Writing `x0` has no effect, and `x0` is not forwarded |
| 5, 7 – 9 | `srai` and `slt` with a negative number, `sltu`, `sub` |
| 11 – 12 | `lui`, and `auipc` (two `auipc`s in a row differ by 4) |
| 13 | `sw` then `lw` straight away, then a load-use stall into `addi` |
| 14 – 17 | `sb` / `lb` / `lbu` with `0x80`, `sh` / `lh` / `lhu` with `0x8001` (sign- vs zero-extend) |
| 18 | `lw` of the word after the byte and halfword stores (checks `ByteEn` only wrote the right bytes) |
| 19 | Load-use into store data, and load-use into a branch |
| 20 | All 6 branch types taken, with an instruction after each that must be flushed |
| 22 | `beq`, `bge`, `bltu` not taken |
| 21 | `jal` to a subroutine and `jalr` back with offset `1`, so bit 0 must be cleared |

(Tests 6 and 10 were removed so the program fits in the 512-byte ROM.)

### Results

| Program | Expected `a0` | `DATA_CACHE = 0` | `DATA_CACHE = 1` |
|---|---|---|---|
| `core_selfcheck` | `0x600D` | PASS (135 cycles) | PASS (152 cycles) |
| `addi_bne` | `0xFE` (254) | PASS (1276 cycles) | PASS (1276 cycles) |
| `li_add` | `0x3E8` (1000) | PASS (7 cycles) | PASS (7 cycles) |
| `lbu_sub` | `0x12C` (300) | PASS (11 cycles) | PASS (24 cycles) |
| `jal_ret` | `0x35` (53) | PASS (28 cycles) | PASS (28 cycles) |
| `pdf` | `0x3C03` | PASS (187447 cycles) | PASS (232338 cycles) |

![run_top_tb.sh results before the pdf fix](images/run_top_tb.png)

*Before the pdf fix: the first 5 programs were run, because `pdf.s` had no data in memory.*

#### Fixing `pdf`

`pdf.s` reads its data from memory at `0x10000`, so the data has to be loaded into memory before it runs. At first nothing loaded it, so `pdf` read zeros and failed with `a0 = 0xC8`: every sample went into bin 0, which reached the limit of 200 first, so the sum was 200 = `0xC8`.

The fix:

- `tests/run_top_tb.sh` packs `tests/reference/gaussian.mem` (one byte per entry) into 32-bit little-endian words, with an `@4000` address line (word `0x4000` = byte `0x10000`), and writes it to `tests/build/pdf_data.mem`.
- For `pdf` only, the script passes `+flash=tests/build/pdf_data.mem` to the simulation.
- `data_mem.sv` and `tw4_main_memory.sv` read that file with `$readmemh` at start-up, so the samples are in RAM before the CPU starts.
- The script also uses `sed` instead of `grep -P` to read the cycle count and `a0`, because `grep` on macOS has no `-P`.

![run_top_tb.sh results after the pdf fix](images/run_top_tb_pdf_fixed.png)

*After the pdf fix: all 12 runs pass, and `pdf` gives `a0 = 0x3C03` with and without the cache.*

### Checking that the test catches bugs

A test that always passes proves nothing, so the hazard unit was broken on purpose (in a copy, not in `rtl/`) and `core_selfcheck` was run again with `DATA_CACHE = 0`:

| Change to the hazard unit | Result |
|---|---|
| Forwarding from Memory on operand A turned off (`ForwardA_E` never `10`) | FAIL, `a0 = 1` (first forwarding test) |
| Load-use stall turned off (`Stall_F = 0`, `Flush_E = redirect`) | FAIL, `a0 = 13` (the first load-use check) |

Both fail at the test written for that case, so a pass really does mean forwarding and load-use stalls work.

---

## 7. How to run

From the repo root:

```bash
./tests/run_top_tb.sh        # both versions
./tests/run_top_tb.sh 0      # no cache only
```

The script needs `riscv64-unknown-elf-as`, `-ld` and `-objcopy` on the `PATH`. If your toolchain has a different prefix, set it, e.g. `RISCV_PREFIX=riscv32-unknown-elf- ./tests/run_top_tb.sh`. The program is linked at `0xBFC00000` (the reset PC) so that `auipc` and the jump targets match the addresses the core really runs at.

To add a program, put it in `tests/asm/` with a `main` label and add `name:expected_a0_in_hex` to `PROGRAMS` in the script.
To run on Vbuddy (needs `vbuddy.cfg` with your USB port in the repo root, and the Vbuddy attached to WSL first):

```bash
./tests/run_top_vbuddy.sh core_selfcheck 600D 1    # program, expected a0 (hex), DATA_CACHE
./tests/run_top_vbuddy.sh addi_bne FE 1 step       # one clock cycle per button press
./tests/run_f1_vbuddy.sh                           # F1, with cache
./tests/run_f1_vbuddy.sh 0 150000                  # F1, no cache, faster lights (DELAY = 150000)
```

Press `q` in the terminal to quit.
---

## 8. Open issues

1. **The instruction ROM is only 512 bytes** (128 instructions). `pdf.s` fits, but bigger programs will need a bigger `instr_mem`.
2. **The testbench stops at the first cycle `a0` equals the expected value.** That is fine for programs that only set `a0` at the end (`core_selfcheck`), but a program that passes through the expected value on the way could pass early.
3. **`fence`, `ecall` and `ebreak`** are still NOPs (see the [control unit](pipelined_cpu_design_stage.md#control-unit)).

---

## Next stage

[Pipelined CPU with cache](../pipelined_cpu_with_cache/pipelined_cpu_with_cache.md): replace `data_mem` with `tw4_cache_top`, and stall the whole pipeline on a cache miss.
