# Hazard Unit Development Log

This log covers the hazard unit for our 5-stage RV32I pipeline。

**Status:** The basic forwarding, load-use and branch/jump control logic has been written and reviewed. A cache-aware revision have **not been confirmed as merged or simulation-tested in the full CPU**.

The hazard unit selects the operands for Execute and tells the pipeline registers when to hold or clear. 

## Hazard unit ports

The stage letters mean Fetch (F), Decode (D), Execute (E), Memory (M) and Writeback (W).

| Input port | Bits each | What the hazard unit reads |
|---|---:|---|
| `opcode_d` | 7 | Decode opcode. Identifies which source registers this instruction actually reads. |
| `rs1_d`, `rs2_d` | 5 | Decode source register numbers. A match with a pending load destination can stall Decode. |
| `rs1_e`, `rs2_e` | 5 | Execute source register numbers used to select forwarding for operands A or B.|
| `rd_e` | 5 | Execute destination.|
| `rd_m`, `rd_w` | 5 | Destinations of the older instructions in Memory and Writeback.|
| `RegWrite_M`, `RegWrite_W` | 1 | Indicate which of those older instructions writes a register and can supply a forwarded result. |
| `ResultSrc_E` | 2 | Execute result selection. `01` identifies a load. |
| `PcSrc_E` | 2 | Execute's next-PC selection. `01` redirects for a taken branch or `jal`, and `10` redirects for `jalr`. |

| Output port | Bits each | What it controls |
|---|---:|---|
| `ForwardA_E`, `ForwardB_E` | 2 | Select the value for `rs1_e` and `rs2_e`, respectively. `00` uses the register operand, `01` selects `Result_W`, and `10` selects `AluResult_M`. |
| `Stall_F`, `Stall_D` | 1 | On a load-use hazard, hold the Fetch PC or the F/D register. |
| `Flush_D` | 1 | Clear F/D on a redirect so the wrong-path instruction in Fetch cannot enter Decode. |
| `Flush_E` | 1 | Clear D/E on a load-use hazard or redirect. This inserts a bubble behind the instruction already in Execute. |

Each `forward_mux` receives its two-bit select on `Forward`. Its three data inputs are `ReadData` (register operand), `Result` (Writeback value) and `AluResult` (Memory-stage ALU value). The selected value leaves on `Forwarded`. All four data ports are 32 bits in this core.

---

## Stage 1: Planning the hazard unit

The five-stage pipeline executes several instructions at once. This introduces dependencies between instructions at different stages: an instruction in Execute may need a register value that an older instruction in Memory or Writeback has not yet written to the register file. A branch resolved in Execute can also make younger instructions in Fetch and Decode invalid.

We separated the required operations into three types:

| Hazard | Example | Solution |
|---|---|---|
| **ALU data dependency (RAW)** | `add x5, x1, x2` followed by `sub x6, x5, x3` | Forward the newer value directly to Execute |
| **Load-use dependency** | `lw x5, 0(x1)` followed by `add x6, x5, x2` | Stall Fetch/Decode for one cycle and insert a bubble into Execute |
| **Control hazard** | A taken `beq`, `jal` or `jalr` | Redirect the PC and flush the two younger instructions |

The Memory stage also uses `cache_top`. Unlike a normal one-cycle data-memory interface, a cache miss (and stores in the current write-through design) can assert `stall` for multiple cycles. This needs **a separate whole-pipeline stall**; it is not the same as the one-cycle load-use bubble.

---

## Stage 2: Forwarding, stalling and flushing

The hazard unit handles three cases without changing the main ALU or control-unit logic:

| Hazard | Detection | Action |
|---|---|---|
| **Data dependency (RAW)** | `rs1_e` / `rs2_e` matches `rd_m` or `rd_w`, with `RegWrite_M/W = 1` and `rd != 0` | Set `ForwardA_E` / `ForwardB_E`: `00` = register file, `01` = Writeback (`Result_W`), `10` = Memory result |
| **Load-use dependency** | `ResultSrc_E == 01` and `rd_e != 0` matches a source register actually used by Decode | Hold PC and F/D (`Stall_F = Stall_D = 1`); insert one bubble into D/E (`Flush_E = 1`) while the load advances |
| **Taken branch / jump** | `PcSrc_E == 01` (taken branch / `jal`) or `10` (`jalr`) | Redirect Fetch to the Execute-stage target and clear F/D and D/E (`Flush_D = Flush_E = 1`) |

**Design decisions:**

- **Memory forwarding takes priority over Writeback** when both stages match; `x0` is never forwarded. Operand A and B are checked independently, and forwarded B also supplies store data (`WriteData_E`).
- **Only real register uses cause a load-use stall.** Decode's opcode identifies whether the instruction reads `rs1`, `rs2`, both or neither, avoiding false stalls from immediate bits.
- **Flush removes wrong-path instructions, not just their data.** Clearing D/E must also clear side-effect controls such as `RegWrite_E` and `MemWrite_E`.
- **Memory forwarding must carry the value actually written to `rd`.** For `jal` / `jalr` this is `PCPlus4_M`, not necessarily `ALUResult_M`; immediately dependent loads are handled by stalling until their data is available.

The corresponding control signals are combined with the cache-stall priority rules in Stage 3.

---

## Stage 3: Cache stall and priority

The CPU Core Development Log specifies `cache_top` as the Memory stage. Its `stall` output is asserted while an operation waits for main memory. If the Memory stage cannot advance, earlier instructions must not overwrite its state, and Writeback must not advance out of synchronisation with the pipeline.

A revised hazard-unit interface therefore includes `CacheStall`, `Stall_E`, `Stall_M` and `Stall_W`.

**Priority decision:** Cache stall > branch/jump flush > load-use stall.

| Condition | Hold PC + F/D | Hold D/E, E/M, M/W | Flush F/D | Flush D/E |
|---|---|---|---|---|
| Normal | No | No | No | No |
| Load-use | Yes | No | No | Yes |
| Taken branch / jump | No | No | Yes | Yes |
| Cache stall | Yes | Yes | No | No |

**This part of the code has not yet been integrated or tested.**

---

## Stage 4: Testing and integration

The basic hazard-unit logic has been reviewed and tested by a testbench. The testbench checks the control outputs.

<p align="center">
  <a href="images/testbench.png">
    <img src="images/testbench.png" alt="Testbench" width="700">
  </a>
</p>


### Integration

1. Connect `ForwardA_E` and `ForwardB_E` to the Execute forwarding muxes. Ensure forwarded `rs2` also reaches `WriteData_M` for stores.
2. Connect `Stall_D` to F/D enable; connect `Flush_D` and `Flush_E` to the clear inputs of F/D and D/E.
3. Connect `Stall_E`, `Stall_M`, `Stall_W` to D/E, E/M and M/W enables for a cache stall. Make sure clear and enable priority matches the hazard unit.


---
