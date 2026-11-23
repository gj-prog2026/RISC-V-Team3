# CPU Core Development Log

[← Back to project plan](../../project_plans/plan_19Nov.md)

This log covers the core RV32I datapath: how we planned it, which modules exist, and the decisions and problems we ran into while putting it together. The goal for this stage (18 – 24 Nov) is a working core that runs RV32I instructions as a 5-stage pipeline (Fetch → Decode → Execute → Memory → Writeback). The hazard unit is added after the core works.

| Stage | Summary |
|-------|---------|
| [1](#stage-1-planning-the-pipeline) | Drew all five stages and the full pipeline (without hazard unit), with `_F` / `_D` / `_E` / `_M` / `_W` signal names. The Memory stage is the cache (`cache_top`) |
| [2](#stage-2-result-mux-design-choice) | Chose a 3-input result mux; `lui` / `auipc` go through the ALU |
| [3](#stage-3-standalone-modules) | Built each block as its own module: PC mux, result mux, ALU, branch logic, IFU, control unit, sign extend. Cache + LSU written and tested, and covers the store unit, data memory and load extend |
| [4](#stage-4-control-unit-and-sign-extend) | Control unit and sign extend written and tested; renamed ports to drop the `_D` suffix; fixed the testbenches |
| [5](#stage-5-integrating-the-core) | Next: register file, `MemRead` in the control unit, pipeline registers, top-level wiring with `cache_top` in Memory, hazard unit (including the cache `stall`) |
| [Open issues](#open-issues-to-fix-before-integration) | Places where the RTL doesn't match the diagrams yet |

---

## Stage 1: Planning the pipeline

<a href="images/full_pipelined_processor_without_hazard_unit.JPG"><img src="images/full_pipelined_processor_without_hazard_unit.JPG" alt="Full pipelined processor without hazard unit" width="100%"></a>

*Click the diagram to open it at full size.*

We drew the datapath one stage at a time, then joined the stages into the full pipeline above. Every signal has a suffix for the stage it belongs to (`_F`, `_D`, `_E`, `_M`, `_W`), so it's clear which pipeline register (`F/D`, `D/E`, `E/M`, `M/W`) each wire passes through.

This version has **no hazard unit**. The forwarding muxes and the stall/flush signals are drawn as placeholders and are added in a later step (see [Execute](#execute)).

The diagrams show a separate store unit, `data_mem` and load extend. These are replaced by the cache (`cache_top`), see [Memory](#memory).

### Fetch

<a href="images/fetch_stage.JPG"><img src="images/fetch_stage.JPG" alt="Fetch stage" align="right" width="300"></a>

- `pc_mux` chooses the next PC, selected by `PCSrc` (from branch logic in Execute):

  | `PCSrc` | Next PC | Used by |
  |---|---|---|
  | `00` | `PCPlus4_F` | normal sequential execution |
  | `01` | `PCTarget` | `jal`, taken branch |
  | `10` | `JalrTarget` | `jalr` |
  | `11` | unused (falls back to `PCPlus4`) | — |

- `pc_counter` is only the PC register. It has an `EN` input driven by the hazard unit, so the PC can be held still during a stall.
- `PC_F` goes to the instruction memory (giving `Instr_F`) and to the `+4` adder (giving `PCPlus4_F`).
- The branch and jump targets are not computed in Fetch. `PCTarget` and `JalrTarget` are computed in Execute and come back to the PC mux. (The Fetch diagram labels them `PCTarget_F` / `JalrTarget_F` and the select line `PCSrc_F`, but they are the same signals as `PCTarget_E`, `JalrTarget_E` and `PCSrc_E`.)

<br clear="right">

### Decode

<a href="images/decode_stage.JPG"><img src="images/decode_stage.JPG" alt="Decode stage" align="right" width="240"></a>

`Instr_D` is split into fields:

| Bits | Goes to |
|---|---|
| `[6:0]` | `op` → control unit |
| `[30]` | `funct7_5` → control unit |
| `[14:12]` | `funct3` → control unit, and passed on as `funct3_D` (branch logic, LSU in `cache_top`) |
| `[19:15]` | `addr1` of the register file, passed on as `Rs1_D` (for forwarding) |
| `[24:20]` | `addr2` of the register file, passed on as `Rs2_D` (for forwarding) |
| `[11:7]` | `Rd_D`, the destination register (it comes back later as `Rd_W`) |
| `[31:7]` | sign extend → `ImmExt_D` |

Only bit 30 of `funct7` goes to the control unit, because that is the only bit that tells `add`/`sub`, `srl`/`sra` and `srli`/`srai` apart.

The register file has two read ports (`addr1` → `RD1_D`, `addr2` → `RD2_D`) and one write port (`addr3` = `Rd_W`, `WD3` = `Result_W`, `WEN3` = `RegWrite_W`), all driven from Writeback.

Control unit outputs: `RegWrite_D`, `ResultSrc_D`, `MemWrite_D`, `Jump_D`, `Branch_D`, `Jalr_D`, `ALUCtrl_D`, `ALUSrcA_D`, `ALUSrcB_D`, `ImmSrc_D`. The cache also needs `MemRead_D` (high for loads), which isn't in the control unit yet (see [Stage 5](#stage-5-integrating-the-core)).

<br clear="right">

### Execute

<a href="images/execute_stage.JPG"><img src="images/execute_stage.JPG" alt="Execute stage" align="right" width="280"></a>

- **Forwarding muxes** (highlighted in yellow, controlled by the hazard unit) sit in front of the ALU on both sides. Each picks between `RD_E` (`00`), `Result_W` (`01`) and `ALUResult_M` (`10`). These are **added later, together with the hazard unit**. Until then, `RD1_E` / `RD2_E` go straight to the `ALUSrcA` / `ALUSrcB` muxes.
- **`ALUSrcA` mux**:

  | `ALUSrcA` | `SrcA_E` | Used by |
  |---|---|---|
  | `00` | `rs1` | most instructions |
  | `01` | `PC_E` | `auipc` |
  | `10` | `0` | `lui` |

- **`ALUSrcB` mux**: `0` = `rs2`, `1` = `ImmExt_E`. The `rs2` value is also passed on as `WriteData` for stores.
- **ALU** gives `ALUResult_E` and the flags `Z`, `N`, `C`, `V`.
- **Branch logic** takes `funct3_E`, `Jump_E`, `Branch_E`, `Jalr_E` and the flags, and outputs `PCSrc_E` back to the PC mux.
- **`PCTarget_E = PC_E + ImmExt_E`** comes from a separate adder and goes to the PC mux (`jal`, branches).
- **`JalrTarget_E = {ALUResult_E[31:1], 1'b0}`**: the ALU computes `rs1 + imm`, and bit 0 is cleared because `jalr` targets must be even. This also goes to the PC mux.
- `Rd_E`, `Rs1_E`, `Rs2_E` and `PCPlus4_E` pass straight through to the next stage.

<br clear="right">

#### Design decision: branches compare using flags

For every branch, the control unit sets `ALUCtrl = 0001` (subtract), and the branch logic uses `funct3` to pick the right flag condition:

| Instr | `funct3` | Taken when |
|---|---|---|
| `beq` | `000` | `Z` |
| `bne` | `001` | `~Z` |
| `blt` | `100` | `N ^ V` |
| `bge` | `101` | `~(N ^ V)` |
| `bltu` | `110` | `~C` |
| `bgeu` | `111` | `C` |

One subtractor handles every comparison, and the control unit doesn't need to know which branch it is.

### Memory

<a href="images/memory_stage.JPG"><img src="images/memory_stage.JPG" alt="Memory stage" align="right" width="300"></a>

The Memory stage is `cache_top` ([cache README](../../Cache_LSU/README.md)): the LSU, the data cache and main memory in one module. It replaces the store unit, `data_mem` and load extend in the diagram, so those three are not written as separate modules.

| `cache_top` port | Connected to | Notes |
|---|---|---|
| `alu_result` (in) | `ALUResult_M` | byte address |
| `rs2data` (in) | `WriteData_M` | store data |
| `funct3` (in) | `funct3_M` | size and sign of the load/store |
| `wr_en` (in) | `MemWrite_M` | |
| `rd_en` (in) | `MemRead_M` | high for loads; new control signal (or `ResultSrc_M == 01`) |
| `load_data` (out) | `LoadData_M` → `M/W` → `LoadData_W` | already aligned and extended |
| `stall` (out) | hazard unit | high while the cache waits for main memory |

- **LSU (store half = the store unit):** `byte_en[3:0]` = mask shifted left by `ALUResult_M[1:0]` (`sb` = `0001`, `sh` = `0011`, `sw` = `1111`), and `wr_data` = `rs2` copied into every byte lane, so the bytes picked by `byte_en` always hold the right value.
- **LSU (load half = load extend):** the word from the cache is shifted right by `ALUResult_M[1:0] * 8`, then sign-extended (`lb`, `lh`) or zero-extended (`lbu`, `lhu`). This happens in Memory, not Writeback.
- **Data cache:** direct-mapped, 64 words, write-through, no-write-allocate (`rtl/Cache/directmap/`). A read hit doesn't stall. A read miss and every store raise `stall` until main memory answers.
- **Main memory** (`main_memory.sv`) is the `data_mem`: 128 KB, word-addressed with byte enables. It sits behind the cache, so the pipeline never talks to it directly.
- The 2-way caches (`rtl/Cache/twoway/`, `tw_cache_top`) have the same ports, so they can be swapped in for the direct-mapped one.
- `RegWrite_M`, `ResultSrc_M`, `Rd_M` and `PCPlus4_M` pass through to Writeback, along with `ALUResult_M` and `LoadData_M`. `funct3_M` no longer needs to go to Writeback.

<br clear="right">

### Writeback

<a href="images/writeback_stage.JPG"><img src="images/writeback_stage.JPG" alt="Writeback stage" align="right" width="260"></a>

- There is **no load extend** in Writeback. `LoadData_W` is the LSU's `load_data` from Memory, carried through `M/W`, and is already aligned and extended for `lb` / `lh` / `lbu` / `lhu` / `lw`.
- The **result mux** (2-bit `ResultSrc_W`) selects `Result_W`:

  | `ResultSrc` | `Result_W` | Used by |
  |---|---|---|
  | `00` | `ALUResult_W` | R-type, I-type ALU, `lui`, `auipc` |
  | `01` | `LoadData_W` | loads |
  | `10` | `PCPlus4_W` | `jal`, `jalr` (return address) |

- `Result_W` goes to the register file's `WD3` port. It also goes back to the forwarding muxes in Execute.
- `RegWrite_W` and `Rd_W` go to the register file (`WEN3`, `addr3`) and to the hazard unit.

<br clear="right">

---

## Stage 2: Result mux design choice

<p align="center">
  <a href="images/result_mux_design_choice.JPG"><img src="images/result_mux_design_choice.JPG" alt="Result mux design choice" width="550"></a>
</p>

`lui` (`rd = imm << 12`) and `auipc` (`rd = PC + (imm << 12)`) can be done in two ways:

| | **3-input result mux** (chosen, left) | **5-input result mux** (right) |
|---|---|---|
| `lui` | ALU computes `0 + ImmExt_E` (`ALUSrcA = 10`) | result mux selects `ImmExt_W` (`ResultSrc = 011`) |
| `auipc` | ALU computes `PC_E + ImmExt_E` (`ALUSrcA = 01`) | result mux selects `PCTarget_W` (`ResultSrc = 100`) |
| `ResultSrc` | 2 bits | 3 bits |
| Extra hardware | 3-input `ALUSrcA` mux in front of the ALU | `ImmExt` and `PCTarget` carried through the `D/E` → `E/M` → `M/W` registers |

**Why we chose the 3-input mux:**

- **Less in the pipeline registers.** In the 5-input design, `ImmExt` has to go `ImmExt_D → ImmExt_E → ImmExt_M → ImmExt_W` and `PCTarget` has to go `E → M → W`. That means both the `E/M` and `M/W` registers need extra input port (and thus flip flops) for two instructions - increasing cost. In the chosen design, `PCTarget_E` goes to the PC mux right after Execute and is never needed again, and `ImmExt_E` is used up by the ALU.
- **Simpler forwarding.** The `lui` / `auipc` result is in `ALUResult_M` like any other ALU results, so the normal forwarding path already covers it, so we don't need to have a 5-input mux.
- **Fewer wasted select line combinations** With 3 inputs only, select line needs only 2 bits with 1 combination wasted whereas for the 5-input mux, 3 bits are required but only 5 are used, wasting 3 combinations

The cost is one more mux in front of the ALU, which adds a small delay to the Execute stage.

> This will replace the 5-input mux in resultmux.sv.

---

## Stage 3: Standalone modules

Each block was written as its own module first, so it could be tested before wiring everything together.

| Module | File | Stage | Status |
|---|---|---|---|
| PC mux | `rtl/PCmux.sv` | F | Written + tested ([details](../../CPUcoreREADME.md)) |
| PC register + IFU | `rtl/Pc_counter.sv`, `rtl/ifu.sv` | F | Written, does not compile yet; doesn't match the diagram yet |
| Instruction memory | `rtl/instr_mem.sv` | F | Written (512-byte, byte-addressed ROM) |
| Control unit | `rtl/control_unit.sv` | D | Written + tested (`MemRead` still to add) |
| Sign extend | `rtl/sign_extend.sv` | D | Written + tested |
| Register file | — | D | **Not written yet** |
| ALU | `rtl/alu.sv` | E | Written (10 ops + `Z`/`N`/`C`/`V` flags), no testbench yet |
| Branch logic | `rtl/branch_logic.sv` | E | Written, no testbench yet |
| Store unit | — | M | Not needed: covered by the LSU in `cache_top` |
| Data memory | — | M | Not needed: covered by `main_memory.sv` in `cache_top` |
| Load extend | — | W | Not needed: covered by the LSU in `cache_top` (done in Memory) |
| Result mux | `rtl/resultmux.sv` | W | Written + tested as 5-input; needs cutting back to 3-input |
| Cache + LSU, direct-mapped (`cache_top`) | `rtl/Cache/directmap/` | M | Written + tested ([cache README](../../Cache_LSU/README.md)) |
| Cache + LSU, 2-way, b = 1 (`tw_cache_top`) | `rtl/Cache/twoway/` | M | Written + tested, same ports as `cache_top` |
| Cache, 2-way, 4-word blocks | `rtl/Cache/twoway_fourblock/` | M | RTL written, not tested yet |

### ALU control encoding

`ALUCtrl` is 4 bits. Bit 0 also selects subtraction (it inverts `SrcB` and adds 1), which is why `sub` is `0001`.

| `ALUCtrl` | Operation |
|---|---|
| `0000` | add |
| `0001` | sub |
| `0010` | and |
| `0011` | or |
| `0100` | xor |
| `0101` | slt |
| `0110` | sltu |
| `0111` | sll |
| `1000` | srl |
| `1001` | sra |

---

## Stage 4: Control unit and sign extend

### Control unit

The control unit is combinational. Every output has a default value at the top of the `always_comb`, so an unknown opcode does nothing (no register write, no memory write, no jump) and no latches are inferred.

| Type | `op` | RegWrite | ResultSrc | MemWrite | ALUSrcA | ALUSrcB | ImmSrc | Other |
|---|---|---|---|---|---|---|---|---|
| R-type | `0110011` | 1 | `00` | 0 | `00` | 0 | — | `ALUCtrl` from `funct3`, `funct7_5` |
| I-type ALU | `0010011` | 1 | `00` | 0 | `00` | 1 | `000` | `ALUCtrl` from `funct3`, `funct7_5` |
| Load | `0000011` | 1 | `01` | 0 | `00` | 1 | `000` | ALU adds |
| Store | `0100011` | 0 | — | 1 | `00` | 1 | `001` | ALU adds |
| Branch | `1100011` | 0 | — | 0 | `00` | 0 | `010` | `Branch = 1`, ALU subtracts |
| `jal` | `1101111` | 1 | `10` | 0 | — | — | `011` | `Jump = 1` |
| `jalr` | `1100111` | 1 | `10` | 0 | `00` | 1 | `000` | `Jalr = 1` |
| `lui` | `0110111` | 1 | `00` | 0 | `10` | 1 | `100` | |
| `auipc` | `0010111` | 1 | `00` | 0 | `01` | 1 | `100` | |

This matches the [result mux design choice](#stage-2-result-mux-design-choice): `ResultSrc` is 2 bits, and `lui` / `auipc` use `ALUSrcA`.

`fence`, `ecall` and `ebreak` are treated as NOPs for now. They will be handled properly once trap support is added (27 Nov gate).

### Sign extend

The input is `Instr[31:7]`, because the immediate bits never come from `[6:0]` (the opcode).

| `ImmSrc` | Type | `ImmExt` |
|---|---|---|
| `000` | I | `{{21{i[31]}}, i[30:20]}` |
| `001` | S | `{{21{i[31]}}, i[30:25], i[11:7]}` |
| `010` | B | `{{20{i[31]}}, i[7], i[30:25], i[11:8], 1'b0}` |
| `011` | J | `{{12{i[31]}}, i[19:12], i[20], i[30:21], 1'b0}` |
| `100` | U | `{i[31:12], 12'b0}` |

**Testing.** Both use GoogleTest with Verilator. The sign extend tests use **negative** immediates on purpose: a positive immediate would pass even if the sign extension was wrong. U-type is the exception, because it doesn't sign extend.

### Naming the ports

**Convention:** module ports have no stage suffix. The suffix belongs to the wire in the top level / pipeline that connects to the port. This means the same module can be reused in any stage, e.g.

```systemverilog
control_unit cu (
    .op(Instr_D[6:0]),
    .RegWrite(RegWrite_D),
    ...
);
```

---

## Stage 5: Integrating the core

Next step:

1. **Remaining modules and corresponding tb to write**:
   - `regfile.sv`: 32 × 32-bit, two read ports, one write port, `x0` always 0. Write on the falling edge (or bypass internally) so an instruction in Decode can read a value written back in the same cycle.
   - `store_unit.sv`, `data_mem.sv` and `load_extend.sv` are **not needed**: `cache_top` already does all three (see [Memory](#memory)).
2. **`MemRead` in the control unit**: `1` for loads, `0` otherwise, carried through `D/E` and `E/M` to `cache_top`'s `rd_en`. (Using `ResultSrc_M == 01` instead also works, since only loads use `ResultSrc = 01`.)
3. **Pipeline registers** (`F/D`, `D/E`, `E/M`, `M/W`) with `enable` (for stalls) and `clear` (for flushes) inputs from the start, so the hazard unit can be added without rewriting them.
4. **Top level without hazard unit**, wired as in the [full pipeline diagram](#stage-1-planning-the-pipeline), with `cache_top` in the Memory stage. Test it with programs that put enough `nop`s between dependent instructions that no hazards happen. The cache stalls on every store and every read miss even without data hazards, so `stall` has to hold the PC and all pipeline registers from the start (e.g. `~stall` into every `enable`).
5. **Basic hazard unit**: forwarding (`Rs1_E`/`Rs2_E` against `Rd_M`/`Rd_W`), load-use stall (through `pc_counter`'s `EN` and the `F/D` enable), and flush on taken branch / jump. It also takes the cache's `stall`: while it is high, the PC and every pipeline register (`F/D`, `D/E`, `E/M`, `M/W`) are frozen, on top of load-use stalls. A cache stall wins over a flush, because the branch in Execute stays there and is handled once the stall ends. Then rerun the programs without the `nop`s.
6. **Program-level tests**: assemble short programs (one per instruction group, plus hazards, plus loads/stores of every size), load them into instruction memory and check the register values at the end.

---
