# Gshare Branch Prediction Unit

## 1. Overview
The unit predicts control-flow direction and target in Fetch and checks the prediction in Execute. It uses non-speculative history: only resolved conditional branches update GHR. No checkpoint or speculative-history rollback is required.

**Configuration:** 5-bit GHR, 32-entry PHT (2-bit saturating counters), 32-entry direct-mapped BTB, EX-stage training. Reset PHT to `01` (weakly not taken) and invalidate the BTB.

### Module responsibilities
| File | Purpose |
|---|---|
| `gshare_logic.sv` | Direction prediction: maintains the 5-bit GHR and 32 two-bit PHT counters; hashes the PC and trains the saved entry. |
| `branch_target_buffer.sv` | Target prediction: 32 direct-mapped entries storing Valid, 25-bit Tag, 32-bit Target and Conditional. |
| `gshare_unit.sv` | Public predictor interface: combines Gshare and BTB, resolves actual next PC, controls training and generates Redirect_E. |
| `ifu.sv / pc_counter.sv` | Select and register the next PC; hold it during a stall. The IFU also returns the instruction and PC + 4. |
| `hazard_unit.sv` | Handles forwarding, load-use stalls, cache stalls and wrong-path flushing using Redirect_E. |
| `instr_mem.sv` | Returns the 32-bit instruction from the byte-addressed instruction ROM. |

### Operation
1. **Predict in Fetch.** Pc_F[6:2] is XORed with the 5-bit GHR to produce PHT_Index_F. The MSB of the selected counter gives GshareTaken_F. In parallel, the BTB uses Pc_F[6:2] as its index and Pc_F[31:7] as its tag. A hit supplies the target and instruction type.
2. **Select the next PC.** On a BTB hit, a conditional branch uses the Gshare direction; JAL/JALR predict taken independently of Gshare. A miss or not-taken prediction selects Pc_F + 4. The resulting address is PredNextPc_F.
3. **Resolve in Execute.** Existing branch logic determines PcSrc_E. The actual next PC is the branch/jump target if taken, or Pc_E + 4 otherwise. JALR uses AluResult_E with bit 0 cleared. Compare the actual address with the saved PredNextPc_E; a mismatch asserts Redirect_E for a valid, advancing EX instruction.
4. **Train and recover.** On the rising clock edge, a valid resolved conditional branch trains PHT[PHT_Index_E] and shifts its actual outcome into GHR. The BTB learns the target and type of every resolved branch/JAL/JALR, including not-taken branches. On a redirect, discard younger instructions and fetch from ActualNextPc_E. Correct predictions do not flush.

The counter states are `00` strongly not taken, `01` weakly not taken, `10` weakly taken and `11` strongly taken. Taken increments up to `11`; not taken decrements down to `00`.

## 2. Public interface — `gshare_unit`
Widths are in bits. All signals with a stage suffix refer to the instruction at that stage.

### Inputs
| Signal | Width | Source | Purpose |
|---|---:|---|---|
| `clk` | 1 | System clock | Rising-edge updates to predictor state. |
| `rst` | 1 | Reset | Active-high reset; clears history and BTB valid bits, initialises PHT counters. |
| `Pc_F` | 32 | IFU / Fetch | Address currently being fetched; indexes PHT and BTB. |
| `ResolveValid_E` | 1 | Top / pipeline control | One valid EX resolution when EX advances; enables training and redirect checks. |
| `Branch_E` | 1 | Decode → EX | Identifies a conditional branch (BEQ, BNE, BLT, BGE, BLTU, BGEU). |
| `Jump_E` | 1 | Decode → EX | Identifies a direct jump (JAL). |
| `Jalr_E` | 1 | Decode → EX | Identifies an indirect jump (JALR). |
| `PcSrc_E` | 2 | Branch logic | Actual decision: 00 sequential, 01 taken branch/JAL, 10 JALR. |
| `Pc_E` | 32 | D/E register | Address of the instruction currently in Execute. |
| `PcTarget_E` | 32 | EX target adder | PC-relative target (Pc_E + ImmExt_E), even for a not-taken branch. |
| `AluResult_E` | 32 | EX ALU | JALR target before clearing bit 0; use forwarded rs1 + immediate. |
| `PHT_Index_E` | 5 | D/E register | Original prediction index, saved in Fetch; selects entry to train. |
| `PredNextPc_E` | 32 | D/E register | Original predicted next PC, used to detect an incorrect path. |

### Outputs
| Signal | Width | Destination | Purpose |
|---|---:|---|---|
| `PHT_Index_F` | 5 | F/D register | Save the index used for the current prediction. |
| `GshareTaken_F` | 1 | Optional debug | Raw PHT direction prediction (before BTB gating). |
| `BTBHit_F` | 1 | Optional debug | Valid entry with a matching PC tag. |
| `BTBTarget_F` | 32 | Optional debug | Stored target on a BTB hit; zero on a miss. |
| `PredTaken_F` | 1 | Optional debug | Effective taken prediction after BTB/type checks. |
| `PredNextPc_F` | 32 | IFU + F/D register | Predicted next address; select it normally and save it with the instruction. |
| `ActualTaken_E` | 1 | Optional debug | True for a taken conditional branch or a valid jump; raw EX decision. |
| `ActualNextPc_E` | 32 | IFU | Correct next address for recovery if Redirect_E is asserted. |
| `Redirect_E` | 1 | IFU + hazard unit | Valid EX instruction has a different actual and predicted next PC. |

## 3. CPU integration and teammate handover
**Top module.** Instantiate gshare_unit once; wire the IFU, EX logic and hazard unit to the ports in Section 2. Generate ResolveValid_E from a valid EX instruction that advances (Valid_E and not Stall_E), and suppress it during reset or an older instruction killing EX. Drive PcEnable_F from Redirect_E or not Stall_F under the existing full-pipeline cache-stall policy.

**Pipeline registers.** Add the three data paths below. Capture them on the same clock edge as their instruction and PC. On reset/flush invalidate the slot and clear relevant controls; on stall hold the metadata. With the current combinational ROM, a normal fetch is valid; use a real fetch-valid handshake if a future instruction cache can wait.

### Required pipeline data
| Fetch | Decode (F/D output) | Execute (D/E output) | Width |
|---|---|---|---:|
| `PHT_Index_F` | `PHT_Index_D` | `PHT_Index_E` | 5 |
| `PredNextPc_F` | `PredNextPc_D` | `PredNextPc_E` | 32 |
| `Valid_F` | `Valid_D` | `Valid_E` | 1 |

Preserve the original PHT index, not a new XOR with the current GHR. PredTaken_F and GHRSnapshot are not required in the pipeline for address-based recovery with non-speculative history. E/M and M/W do not need extra predictor data.

### Control behaviour (priority order, excluding reset)
| Condition | PC | F/D | D/E | GHR/PHT training |
|---|---|---|---|---|
| Cache stall | Hold | Hold | Hold | No |
| Incorrect predicted path | ActualNextPc_E | Flush | Flush | Yes, if conditional |
| Load-use hazard | Hold | Hold | Flush / bubble | No (EX load) |
| Normal / correct prediction | PredNextPc_F | Advance | Advance | Yes, if valid conditional |

A normal load-use hazard has a load in EX, so it does not train Gshare. The current EX instruction is not killed by Flush_E; Flush_E clears the younger instruction entering EX. BTB training occurs for valid resolved control-flow instructions only.
