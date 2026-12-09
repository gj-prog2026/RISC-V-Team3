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

The index is calculated by XORing `Pc_F[6:2]` with the GHR. The most significant bit of the selected counter determines whether the branch is predicted taken.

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

Conditional branches use the Gshare direction prediction, while JAL and JALR are predicted taken whenever a matching BTB entry is available.

If the BTB misses, the CPU continues fetching from PC + 4.

### 1.3 Pipeline Datapath

The predictor communicates mainly with the Fetch, Decode and Execute stages.

**Fetch (F)**

The current PC is sent to both the Gshare logic and the BTB. Their outputs are combined to generate `PredNextPc_F`, which is returned to the IFU for the next fetch.

**Decode (D)**

The prediction information is carried through the F/D and D/E pipeline registers alongside the original instruction. No additional prediction calculation is required in Decode.

**Execute (E)**

The existing branch logic determines the actual branch outcome. The predictor calculates the actual next PC and compares it with the prediction made in Fetch.

If the prediction is correct, the pipeline continues normally. Otherwise, the predictor generates `Redirect_E`, and the hazard unit flushes the younger instructions.

The actual branch result is also used to update the GHR, PHT and BTB as appropriate.

**Memory and Writeback (M/W)**

No additional predictor logic is required in these stages, as branch resolution and predictor training take place in Execute.

### 1.4 Design Decisions

We chose non-speculative GHR updates to keep the implementation simple. The GHR is updated only when a valid conditional branch is resolved in Execute.

This avoids the need for history checkpoints and rollback mechanisms.

## 2. Interfaces and Communication

The `gshare_unit` acts as the main interface between the branch predictor and the rest of the CPU.

### 2.1 Input Signals

| Signal | Width | Description |
|---|---:|---|
| `clk` | 1 | System clock. |
| `rst` | 1 | Resets the predictor state. |
| `Pc_F` | 32 | Current instruction address in Fetch. |
| `ResolveValid_E` | 1 | Indicates that a valid Execute instruction can be resolved. |
| `Branch_E` | 1 | Identifies a conditional branch. |
| `Jump_E` | 1 | Identifies a JAL instruction. |
| `Jalr_E` | 1 | Identifies a JALR instruction. |
| `PcSrc_E` | 2 | Actual branch or jump decision from the branch logic. |
| `Pc_E` | 32 | Address of the instruction in Execute. |
| `PcTarget_E` | 32 | Actual PC-relative branch or jump target. |
| `AluResult_E` | 32 | ALU result used to calculate the JALR target. |
| `PHT_Index_E` | 5 | Original PHT index calculated in Fetch. |
| `PredNextPc_E` | 32 | Original predicted next PC calculated in Fetch. |

### 2.2 Output Signals

| Signal | Width | Description |
|---|---:|---|
| `PHT_Index_F` | 5 | PHT index used for the current prediction. |
| `GshareTaken_F` | 1 | Raw direction prediction from the Gshare logic. |
| `BTBHit_F` | 1 | Indicates a valid BTB hit. |
| `BTBTarget_F` | 32 | Predicted target address from the BTB. |
| `PredTaken_F` | 1 | Final prediction after combining Gshare and BTB results. |
| `PredNextPc_F` | 32 | Predicted next instruction address. |
| `ActualTaken_E` | 1 | Actual branch or jump outcome. |
| `ActualNextPc_E` | 32 | Actual next instruction address. |
| `Redirect_E` | 1 | Indicates that the predicted instruction path is incorrect. |

### 2.3 Integration with Existing Modules

| Module | Integration |
|---|---|
| Top Module | Connects the predictor to the Fetch, Execute and hazard units. Generates `ResolveValid_E` and `Stall_F`. |
| IFU | Selects between `PredNextPc_F` and `ActualNextPc_E` according to `Redirect_E`. |
| PC Counter | Updates or holds the PC according to the enable signal. |
| F/D Register | Stores `PHT_Index_F`, `PredNextPc_F` and the instruction valid bit. |
| D/E Register | Passes the saved prediction information to Execute. |
| Branch Logic | Provides the actual branch decision through `PcSrc_E`. |
| Hazard Unit | Uses `Redirect_E` to control pipeline flushing while maintaining existing stall and forwarding functionality. |

The prediction information must follow the same stall and flush behaviour as its corresponding instruction.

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

**Solution:** Replaced the original redirect condition with `Redirect_E`, which is generated by comparing `PredNextPc_E` and `ActualNextPc_E`.

Comparing the complete addresses also allows the predictor to detect incorrect target predictions, particularly for JALR.

### 3.5 Repeated Predictor Updates During Stalls

When a cache stall occurs, an instruction may remain in Execute for several clock cycles.

Without an update enable, the same branch could repeatedly update the GHR and PHT, resulting in incorrect branch history and counter values.

**Solution:** Added `ResolveValid_E` so that the top module can enable predictor training only when a valid Execute instruction advances.

The resolving branch can still train the predictor when it causes younger instructions to be flushed.

## 4. Testing and Current Status

Separate testbenches were prepared using Verilator for:

- `gshare_unit`
- `gshare_logic`
- `branch_target_buffer`
- `ifu`
- `hazard_unit`

The testbenches cover predictor initialisation, counter saturation, GHR updates, BTB collisions, target prediction, pipeline stalls and redirect control. VCD waveform output is also available for debugging with GTKWave.