# Gshare Predictor — Development Log

## 1. Architecture and Datapath

We added a Gshare branch predictor to reduce unnecessary pipeline flushes and improve CPU performance. The main idea is to predict the next PC in the Fetch stage instead of waiting until the branch is resolved in Execute.

We decided to split the branch predictor into three main modules:

| Module | Description |
|---|---|
| `gshare_logic.sv` | Predicts whether a conditional branch will be taken using the global branch history. |
| `branch_target_buffer.sv` | Stores previously resolved branch and jump target addresses. |
| `gshare_unit.sv` | Combines direction and target predictions, checks prediction results and controls predictor updates. |

### 1.1 Gshare Logic

The direction predictor consists of:

- A 5-bit Global History Register (GHR).
- A 32-entry Pattern History Table (PHT).
- A 2-bit saturating counter in each PHT entry.
- XOR logic for calculating the PHT index.

The index is calculated by XORing `Pc_F[6:2]` with the GHR. The most significant bit of the selected counter determines whether the branch is predicted taken. On reset, the GHR is cleared and each counter starts at `01` (weakly not taken).

Instead of predicting a branch based only on its previous behaviour, Gshare also considers the outcomes of recent branches. This allows the predictor to learn correlations between different branches.

### 1.2 Branch Target Buffer

The Gshare logic only predicts the branch direction. We added a Branch Target Buffer (BTB) to provide the target address.

The BTB contains 32 direct-mapped entries. Each entry stores:

| Field | Width | Description |
|---|---:|---|
| Valid | 1 bit | Indicates whether the entry is valid. |
| Tag | 25 bits | Identifies the instruction address. |
| Target | 32 bits | Stores the branch or jump target. |
| Conditional | 1 bit | Distinguishes conditional branches from unconditional jumps. |

On a BTB hit, `BTBConditional_F` tells `gshare_unit` whether the entry is a conditional branch. Conditional branches use the Gshare direction prediction, while JAL and JALR are predicted taken whenever a matching BTB entry is available.

On a BTB miss, the predictor selects `Pc_F + 4`. Reset clears all 32 valid bits. When a conditional branch resolves, we store its PC-relative target even if the branch falls through. JAL stores its PC-relative target, and JALR stores the register-based target with bit 0 cleared.

### 1.3 Pipeline Datapath

In the final `complete_cpu` source tree, `rtl/top.sv` instantiates the predictor as `gshare_unit bp`. The CPU uses the shared IFU, PC counter, pipeline registers and hazard unit in `rtl/`.

The sketch follows `PredNextPc_F` and `PHT_Index_F` through both pipeline registers. When a conditional branch resolves in Execute, we compare the saved prediction with `ActualNextPc_E` and use the saved index to train the counter that Fetch read.

[![Fetch, Decode and Execute datapath showing the predicted next PC, PHT index and feedback from Execute](images/gshare-datapath.jpg)](images/gshare-datapath.jpg)

**Fetch (F)**

The IFU sends the fetch PC (`PC_F`) to both the Gshare logic and the BTB. We use this virtual address to look up the prediction. The MMU supplies the physical address for the instruction read. With the PC enabled, the IFU takes `PredNextPc_F` when its `Redirect_E` input is low.

**Decode (D)**

The prediction information is carried through the F/D and D/E pipeline registers alongside the original instruction. No additional prediction calculation is required in Decode.

**Execute (E)**

The existing branch logic determines the actual branch outcome. The predictor selects `Target_E` for a taken branch or jump and `Pc_E + 4` for fall-through. When `ResolveValid_E` is high and reset is clear, it compares the saved `PredNextPc_E` with `ActualNextPc_E`. A mismatch raises the predictor's `Redirect_E` output, which connects to `BpRedirect_E` in the CPU.

Training has its own enables. A resolved conditional branch asserts `UpdateValid_E` for the GHR and PHT. A resolved conditional branch, JAL or JALR asserts `BTBUpdateValid_E` for the BTB. A correctly predicted branch still trains both tables.

**Memory and Writeback (M/W)**

Branch resolution and training take place in Execute. An older instruction with `RedirectPending_M` set in Memory blocks a younger instruction from resolving. When Memory raises `PrivilegeRedirect` for a trap, return or serialising instruction, the IFU takes `PrivilegePC` with priority over the Execute redirect.

### 1.4 Design Decisions

We chose non-speculative GHR updates to keep the implementation simple. The GHR is updated only when a valid conditional branch is resolved in Execute.

This avoids the need for history checkpoints and rollback mechanisms.

## 2. Interfaces and Communication

The tables show the ports of `gshare_unit` and their connections on the `bp` instance in `rtl/top.sv`.

### 2.1 Input Signals

| Signal | Width | CPU connection | Description |
|---|---:|---|---|
| `clk` | 1 | `clk` | System clock. Training takes place on the rising edge. |
| `rst` | 1 | `rst` | Active-high synchronous reset for the GHR, PHT and BTB. |
| `Pc_F` | 32 | `PC_F` | Current instruction address in Fetch. |
| `ResolveValid_E` | 1 | `ResolveValid_E` | Enables the next-PC check and allows training for the instruction in Execute. |
| `Branch_E` | 1 | `Branch_E` | Identifies a conditional branch. |
| `Jump_E` | 1 | `Jump_E` | Identifies a JAL instruction. |
| `Jalr_E` | 1 | `Jalr_E` | Identifies a JALR instruction. |
| `PcSrc_E` | 2 | `PCSrc_E` | Branch logic decision. For a branch or jump, `00` selects fall-through, `01` the PC-relative target and `10` the JALR target. |
| `Pc_E` | 32 | `PC_E` | Instruction PC used to update the BTB and calculate fall-through. |
| `PcTarget_E` | 32 | `PCTarget_E` | `PC_E + ImmExt_E` for branches and JAL. The top level selects `PCPlus4_E` during FENCE.I. |
| `AluResult_E` | 32 | `ALUResult_E` | Register plus immediate for JALR. The predictor clears bit 0 to form the target. |
| `PHT_Index_E` | 5 | `PHT_Index_E` | Original PHT index carried from Fetch through the F/D and D/E registers. |
| `PredNextPc_E` | 32 | `PredNextPc_E` | Predicted next PC carried through the same registers with the instruction. |

### 2.2 Output Signals

| Signal | Width | CPU connection | Description |
|---|---:|---|---|
| `PHT_Index_F` | 5 | `PHT_Index_F` | PHT index captured by the F/D register. |
| `GshareTaken_F` | 1 | Open | Raw direction prediction from the Gshare logic. |
| `BTBHit_F` | 1 | Open | Indicates a valid BTB tag match. |
| `BTBTarget_F` | 32 | Open | Target address returned on a BTB hit. |
| `PredTaken_F` | 1 | Open | High on a BTB hit if the entry is unconditional or Gshare predicts taken. |
| `PredNextPc_F` | 32 | `PredNextPc_F` | Predicted next PC sent to the IFU and saved in the F/D register. |
| `ActualTaken_E` | 1 | `Taken_E` | Actual branch or jump outcome, also used by the target alignment check. |
| `ActualNextPc_E` | 32 | `ActualNextPc_E` | Resolved next PC used for Execute redirects and target alignment. |
| `Redirect_E` | 1 | `BpRedirect_E` | Indicates a mismatch between the predicted and actual next PC on a valid resolution. |

The four outputs marked open are used inside `gshare_unit` to form `PredNextPc_F`. The predictor testbench also reads them individually.

### 2.3 Integration with Existing Modules

The red paths in the sketch show how Execute sends the corrected PC back to the IFU and how the hazard unit flushes the younger instructions through `Flush_D` and `Flush_E`. Section 3.5 gives the full `ResolveValid_E` condition used in the final CPU.

[![Pipeline control sketch showing the redirect to the IFU and the flush signals to the F/D and D/E registers](images/gshare-pipeline-control.jpg)](images/gshare-pipeline-control.jpg)

| Module | Integration |
|---|---|
| Top Module | Generates `ResolveValid_E` and combines the predictor's correction with the FENCE.I refetch request to form the CPU's `Redirect_E`. |
| IFU | Selects the predicted PC or the redirect address supplied by the top level. For the instruction read, `InstrRead`, `FetchPA` and `RamInstr` connect to `InstrRead_F`, `FetchPA_F` and `ICInstr_F`. |
| PC Counter | The IFU drives `Enable` with `~StallF`. The counter takes the selected next PC when enabled and holds it during a stall. |
| F/D Register | Captures `PHT_Index_F`, `PredNextPc_F` and `Valid_F` under `~Stall_D`. A flush clears them together, as does `StopFetch` when `Stall_D` is low. |
| D/E Register | Carries `PHT_Index_D`, `PredNextPc_D` and `Valid_D` into Execute under `~Stall_E`. Either `Flush_E` or `PrivilegeFlush` clears the register. |
| Branch Logic | Drives `PCSrc_E`. Its jump input includes `FenceI_E`, while the predictor's `Jump_E` input receives only the JAL decode. |
| Hazard Unit | Drives `Stall_F` when Decode stalls or when its `ICacheMiss` input is high without an Execute redirect. An Execute redirect flushes younger instructions through `Flush_D` and `Flush_E`. FENCE.I waits in Execute for `ICacheFlushDone`. |
| Privilege Unit | Supplies `RedirectPending_M`, `PrivilegeRedirect`, `PrivilegePC` and `PrivilegeFlush`. Either `WFIStall` or `InterruptRequest` asserts `StopFetch`. |

The top level uses `Redirect_E = BpRedirect_E || (ResolveValid_E && FenceI_E)`. A completed FENCE.I always refetches `PC + 4`, even when Fetch predicted that address correctly. Both predictor training enables are low for FENCE.I.

The IFU instance receives these four connections. An accepted redirect lets the PC advance even when `Stall_F` or `StopFetch` is high.

```systemverilog
.StallF         ((Stall_F || StopFetch) && !PrivilegeRedirect && !Redirect_E),
.Redirect_E     (PrivilegeRedirect || Redirect_E),
.PredNextPc_F   (PredNextPc_F),
.ActualNextPc_E (PrivilegeRedirect ? PrivilegePC : ActualNextPc_E)
```

## 3. Problems Encountered and Solutions

### 3.1 Incorrect PC Bits for PHT Indexing

The initial implementation used `Pc_F[6:0]` when calculating the PHT index.

Since the GHR and PHT index are both five bits wide, this caused a width mismatch. It also included the two lowest PC bits, which are always zero for RV32I instructions.

**Solution:** Changed the selected PC bits to `Pc_F[6:2]`. This allows all five PC bits to contribute useful address information.

### 3.2 BTB Tag Width and Address Aliasing

The initial BTB implementation used a seven-bit tag, `PC[6:0]`. This discarded most of the upper PC bits, meaning different instruction addresses could produce false BTB hits.

**Solution:** Changed the tag width to 25 bits using `PC[31:7]`, while retaining `PC[6:2]` as the five-bit index.

Different instructions mapping to the same BTB entry can now be distinguished correctly through tag comparison.

### 3.3 Preserving the Original PHT Index

The GHR may change between the Fetch and Execute stages because other branches can be resolved in the meantime.

Recalculating the PHT index in Execute could therefore update a different counter from the one originally used for prediction.

**Solution:** Designed the pipeline interface to carry the original PHT index through the F/D and D/E registers. Predictor training uses `PHT_Index_E` rather than recalculating the index.

### 3.4 Unnecessary Pipeline Flushes

The original hazard unit flushed the pipeline whenever a branch or jump was taken.

With branch prediction, this behaviour would also flush correctly predicted instructions, removing the performance benefit of the predictor.

**Solution:** We compare `PredNextPc_E` and `ActualNextPc_E` on a valid resolution. A difference raises `BpRedirect_E` in the top level. A correctly predicted taken branch can therefore advance without flushing younger instructions.

Comparing the complete addresses also catches a JALR with the right direction but the wrong target. A sequential instruction with a stale BTB prediction can use the same check to return to `Pc_E + 4`.

### 3.5 Repeated Predictor Updates During Stalls

When a cache stall occurs, an instruction may remain in Execute for several clock cycles.

Without an update enable, the same branch could repeatedly update the GHR and PHT, resulting in incorrect branch history and counter values.

**Solution:** We qualify `ResolveValid_E` in `rtl/top.sv` with the Execute valid bit, the Execute stall, older redirects and the fault checks.

```systemverilog
assign ResolveValid_E = Valid_E && !Stall_E && !RedirectPending_M &&
                        !FetchFault_E && !Illegal_E && !Misaligned_E;
```

We use `Taken_E` to check target alignment. If a taken target has either low address bit set, `Misaligned_E` blocks training and the normal prediction redirect. The target and fault travel to Memory for trap handling. A legal branch that causes a misprediction still trains once on the edge that flushes the younger instructions.

## 4. Testing and Current Status

During development we prepared five standalone Verilator testbenches in `RISC-V-Team3/tests/tb/Gshare_predictor/`. We checked them against the final CPU RTL.

| Development testbench | Result with the final RTL |
|---|---|
| `gshare_unit` | Passed 549 checks covering direction and target prediction, saved-index training and redirects. |
| `gshare_logic` | Passed 310 checks covering reset, GHR updates and counter saturation. |
| `branch_target_buffer` | Passed 477 checks covering tag matches, collisions, target updates and reset. |
| `hazard_unit` | Passed 171 checks covering forwarding, stalls and redirect control. |
| `ifu` | The development bench fails to compile against the final IFU. It drives the old `PcEnable_F` input. The final IFU accepts `StallF` and drives the PC counter's enable internally. |

In the `gshare_unit` test, we changed a JALR target from `0x400` to `0x500`. Execute raised `Redirect_E` when it compared the new target with the saved prediction of `0x400`.

![Standalone gshare_unit run passing all 549 checks](images/gshare-unit-test.png)

For `gshare_logic`, we gave each of the 32 PHT entries one taken update from its reset state of `01`. We then read each entry and checked that it predicted taken.

![Standalone gshare_logic run passing all 310 checks](images/gshare-logic-test.png)

We checked the BTB tag comparison using `0x114` and `0x1114`, which map to the same entry. After the second write, `0x1114` hit and `0x114` missed.

![Standalone branch_target_buffer run passing all 477 checks](images/branch-target-buffer-test.png)

The standalone predictor benches produce VCD waveforms for GTKWave. The final package also includes its own hazard testbench in `tests/tb/privilege_mode/hazard_unit/`, which passed 740 checks.

For the integrated CPU we ran `bash tests/run_top_tb.sh` in `complete_cpu`. The branch self-check in `tests/asm/branch_pred.s` exercises loops, changing branch directions, indirect jumps and wrong-path instructions. It reached the expected `a0 = 0x600D` after 547 cycles with `DATA_CACHE=0` and 566 cycles with `DATA_CACHE=1`. All 23 programs passed in both configurations, including the FENCE.I and precise-trap tests (46 runs in total).