# Stage 6: Output arbiter, FPU top and FP register file

[← Previous: stage 5, conversion](../stage5_conv/README.md) · [FPU dev log index](../README.md)

This is the final stage of the FPU. The four execution units from stages 2–5 are put behind a single interface, the one planned in stage 1:

- a **dispatch** decoder that sends each instruction to the right unit,
- a **round-robin output arbiter** that decides which finished result goes back to the core each cycle,
- **`fpu_top`**, which connects them,
- the **FP register file** (`f0`–`f31`), which lives in the core and is what the FPU reads from and writes back to.

Before connecting anything, the unit interfaces were made consistent. The main change was adding `flush_i` to the FMA (section 2).

> **Status:** done and verified. The FMA with flush passes 36/36, the arbiter 8/8, `fpu_top` 11/11 and the FP register file 8/8.

---

## 1. Overall structure

```
                        ┌──────────────┐
                 sel[0] │   fma_top    │──┐ out_valid, result, status, tag
             ┌─────────►│  (4 stages)  │◄─┼─ out_ready[0]
             │          └──────────────┘  │
             │          ┌──────────────┐  │
 op_i ─► dispatch sel[1]│ divsqrt_top  │──┤
         (one-hot) ────►│ (multicycle) │◄─┼─ out_ready[1]        ┌─────────────┐
             │          └──────────────┘  ├────── valid[3:0] ───►│ fpu_arbiter │──► grant[3:0] ─► output mux ─► result_o, status_o, tag_o
             │          ┌──────────────┐  │                      │ (round-     │──► out_valid_o
             │   sel[2] │ noncomp_top  │──┤◄───── ready[3:0] ────│   robin)    │◄── out_ready_i (core)
             ├─────────►│  (1 cycle)   │  │                      └─────────────┘
             │          └──────────────┘  │
             │          ┌──────────────┐  │
             │   sel[3] │   conv_top   │──┘
             └─────────►│  (2 stages)  │
                        └──────────────┘
 in_valid_i ─► AND sel ─► each unit's in_valid_i
 in_ready_o ◄─ OR(unit in_ready & sel)
 busy_o     ◄─ OR(unit busy)
 operands_i, op_i, op_mod_i, rnd_mode_i, tag_i, flush_i ─► every unit (broadcast)
```

The unit order is fixed and used everywhere (dispatch, arbiter, mux):

| Index | Unit | `op_i` values | Latency (cycles from handshake to `out_valid_o`) | Throughput |
|---|---|---|---|---|
| 0 | `fma_top` | `FMADD`, `FNMSUB`, `ADD`, `MUL` | 4 | 1 per cycle |
| 1 | `divsqrt_top` | `DIV`, `SQRT` | 15 (normal), 1 (special case) | 1 at a time |
| 2 | `noncomp_top` | `SGNJ`, `MINMAX`, `CMP`, `CLASSIFY` | 1 | 1 per cycle |
| 3 | `conv_top` | `F2I`, `I2F` | 2 | 1 per cycle |

**No extra latency at the top.** Every unit already ends in a register (FMA stage R, divsqrt `out_reg`, noncomp `out_reg`, conv stage 2). So the arbiter and output mux only add combinational logic after a register, not a new pipeline stage. The latency of each op through `fpu_top` is the same as through its unit on its own, as long as it wins arbitration immediately.

---

## 2. Making the unit interfaces consistent

The stage 1 plan said every unit should have the same handshake so the top could treat them all the same way. When the units were lined up side by side, three things didn't match:

| Mismatch | Before | After | Why |
|---|---|---|---|
| Flush | `fma_top` had **no** `flush_i`; divsqrt, noncomp and conv did | `flush_i` added to `fma_top` | a single `flush_i` at the top must clear *every* unit (section 2.1) |
| Clock name | `clk` (fma, divsqrt) vs `clk_i` (noncomp, conv) | `clk` in every unit; `clk_i` only on `fpu_top` | one name inside the FPU; the top keeps the `_i` convention of its port list |
| Operand port | unpacked `[3]` (fma, divsqrt) vs packed `[2:0][31:0]` (noncomp) | unpacked `operands_i[3]` in every 3-operand unit | `fpu_top` can pass the same array straight through, without repacking |

`conv_top` keeps its single `operand_i` (conversions only read rs1), so the top connects `operands_i[0]` to it. `noncomp_top` still has no `op_mod_i`, because it reads the variant from funct3 on `rnd_mode_i` (see stage 4).

### 2.1 Adding flush to the FMA

**Why it was needed.** The FMA was built first (stage 2), before the handshake for the other units had been settled, so it never got a flush. Without one, a `flush_i` at the top would clear divsqrt, noncomp and conv but leave up to four FMA instructions in flight. Those would then come out later and write back results (and clear scoreboard bits) for instructions the core had already squashed.

**How it works.** Two small changes in `fma_top`:

```
.rst(rst | flush_i)                    // on all four pipeline registers: UX, XA, AN, NR
assign in_ready_o = advance & ~flush_i;
```

1. **Flush acts as a reset on every pipeline register.** This clears `valid_X`, `valid_A`, `valid_N` and `valid_R` in the same edge, so everything in flight disappears, including a finished result stalled in stage R. The pipeline registers already had a reset branch, so this reuses it instead of adding a separate flush path. (It also clears the data fields. That isn't needed, since data is only read while its valid bit is 1, but it costs nothing extra because the reset branch was already there.)
2. **`in_ready_o` is forced low during a flush.** Without this there's a race. If the core presents an FMA op in the same cycle as the flush, it sees `in_valid_i & in_ready_o` and thinks the op was accepted. But on that same edge the UX register is reset, so the op is silently lost. Dropping `in_ready_o` makes that cycle a "not accepted" cycle instead, so the core's handshake and the unit always agree.

**Verification.** Three tests were added to `fma_top_tb.cpp`:

| Test | Checks |
|---|---|
| `FlushInFlight` | 3 ops sitting in stages X, A, N are flushed: nothing comes out for 10 cycles, and a new `fmadd` afterwards gives the right result (pipeline recovered cleanly) |
| `FlushSameCycle` | an op presented in the flush cycle sees `in_ready_o = 0` and never comes out |
| `FlushStalledResult` | a finished result held in stage R (`out_ready_i = 0`) is also discarded; `busy_o` drops |

All earlier FMA tests were re-run with the new port, so this is the full regression of the unit (36/36):

![fma_top testbench passing after flush_i was added, including FlushInFlight, FlushSameCycle and FlushStalledResult](images/fma_verify_updated_top_with_flush_pass.png)

---

## 3. Dispatch

```systemverilog
case (op_i)
    FMADD, FNMSUB, ADD, MUL:      sel[0] = 1;   // fma
    DIV, SQRT:                    sel[1] = 1;   // divsqrt
    SGNJ, MINMAX, CMP, CLASSIFY:  sel[2] = 1;   // noncomp
    F2I, I2F:                     sel[3] = 1;   // conv
    default:                      ;             // sel = 0
endcase

u_in_valid = {4{in_valid_i}} & sel;
in_ready_o = |(u_in_ready & sel);
```

- **One-hot `sel`.** Exactly one bit is set for every supported op, so `in_valid_i` reaches exactly one unit. All the other inputs (`operands_i`, `op_i`, `op_mod_i`, `rnd_mode_i`, `tag_i`) are just broadcast to every unit. A unit only acts on them when its own `in_valid_i` is high, so no muxing is needed on the input side.
- **`in_ready_o` follows only the selected unit.** A busy divider stalls only the next `DIV`/`SQRT`. An `FADD` presented in the same cycle is still accepted by the FMA. This is the whole point of separate units: a long divide doesn't block the rest of the FPU.
- **Unsupported ops.** The core is responsible for only sending ops from `fpu_op` (that's the contract written at the top of `fpu_top.sv`). If something else arrives, `sel = 0`. Then `in_ready_o = 0`, so the core **stalls** instead of the op being accepted and lost (which would leave its scoreboard bit set forever, and the core would deadlock). There's also an immediate assertion, `assert (!(in_valid_i && sel == '0))`. `verify_fpu_top.sh` builds with `--assert`, so a contract violation shows up as an error in simulation straight away, not as a silent hang.

---

## 4. Round-robin output arbiter (`fpu_arbiter`)

### 4.1 Why it's needed, and why round-robin

The units have different latencies, so in any cycle more than one of them can have a finished result waiting. For example, a `DIV` that started 15 cycles ago finishes in the same cycle as an `FADD` that started 4 cycles ago. The core has a single writeback port for FP results, so only one can leave per cycle. Something has to choose.

As planned in stage 1, I chose **round-robin** over a fixed priority:

- With a **fixed priority** (e.g. FMA always wins), a steady stream of FMA ops could keep the divider's result waiting forever. While divsqrt is stuck in `DONE` it can't take a new instruction, so every later `DIV` would stall the core too. That's *starvation*.
- **Round-robin** gives the units turns, so any waiting unit is served after at most **N − 1 = 3** other results. That's a hard bound, and the random test checks it (section 8.2).
- A FIFO "ticket" order (the other option from stage 1) isn't needed. The core's scoreboard already handles RAW/WAW hazards between FP instructions, so results don't have to come back in program order.

### 4.2 Interface

| Port | Dir | Meaning |
|---|---|---|
| `valid_i[N-1:0]` | in | `out_valid_o` of each unit |
| `out_ready_i` | in | the core can take a result this cycle |
| `grant_o[N-1:0]` | out | one-hot: which unit wins this cycle (all 0 if nothing is valid). Drives the output mux. |
| `ready_o[N-1:0]` | out | each unit's `out_ready_i` |
| `out_valid_o` | out | some unit is granted, so `fpu_top.out_valid_o` |

`N` is a parameter (4 here).

### 4.3 Picking the winner

The arbiter keeps a pointer `ptr` to the unit that gets **first chance** this cycle. It searches from `ptr` upwards, wrapping around, and grants the first unit that has a valid result:

```
for k = 0 … N−1:
    idx = (ptr + k) mod N
    if valid_i[idx] and nothing found yet: grant idx
```

The loop is written as a `for` in `always_comb` with a `found` flag. It unrolls into a small chain of 4 priority checks starting at `ptr`. The `mod N` comes for free by truncating `ptr + k` to `PTR_WIDTH` bits. That only works because N is a power of two (N = 4, `PTR_WIDTH = 2`). A non-power-of-two N would need an explicit wrap.

**Example** with all four units valid and `ptr = 2`: the search order is 2, 3, 0, 1, so unit 2 wins.

### 4.4 Handshake outputs

```
out_valid_o = |grant_o
ready_o     = grant_o & {N{out_ready_i}}
```

Only the **granted** unit ever sees `out_ready_i = 1`. Every other unit sees 0, so it holds its result exactly as if the core had stalled it, and nothing is lost or duplicated. Each unit already holds its output while `out_ready_i` is low (that was verified per unit in stages 2–5), so the arbiter doesn't need any storage of its own.

### 4.5 Moving the pointer

```
if (rst)                          ptr <= 0;
else if (out_valid_o & out_ready_i) ptr <= win_idx + 1;   // handshake: next unit gets first chance
else if (out_valid_o)             ptr <= win_idx;         // stalled: lock onto the current winner
```

- **After a handshake,** the pointer moves to the unit *just after* the winner. That unit gets first chance next time, which is what makes it round-robin. The winner goes to the back of the queue.
- **While stalled** (`out_valid_o` but no `out_ready_i`), the pointer is set to the **winner itself**. This is subtle but necessary. The valid/ready rule says that once `out_valid_o` is high, `result_o`/`tag_o` must not change until the handshake. Without the lock, a different unit could become valid during the stall at a position *between* `ptr` and the winner. Because it's earlier in the search order, it would steal the grant, and `result_o` would change in the middle of a stall. Pinning `ptr` to the winner makes the winner the first unit checked next cycle, and since its `valid_i` stays high until it's taken, it keeps the grant.

**Timeline of the stall lock** (this is the `StallLocksAgainstNewRequester` test):

| Cycle | `valid_i` | `out_ready_i` | `ptr` (start of search) | Grant | Note |
|---|---|---|---|---|---|
| 0 | `0100` | 0 | 0 | unit 2 | only unit 2 valid. Stalled, so `ptr ← 2` |
| 1 | `0110` | 0 | 2 | unit 2 | unit 1 is now valid too and would win a search from 0, but the search starts at 2, so the grant holds |
| 2 | `0110` | 1 | 2 | unit 2 | handshake, so `ptr ← 3` |
| 3 | `0010` | 1 | 3 | unit 1 | search 3, 0, 1, so unit 1 wins |

### 4.6 Combinational paths

`grant_o` depends only on `valid_i` (each unit's output valid bit, which comes straight from a register) and `ptr` (a register). So `result_o`, `tag_o`, `status_o` and `out_valid_o` are a short path: register → 4-way priority search → mux → core.

One path does go through combinationally: **core `out_ready_i` → arbiter `ready_o` → unit `out_ready_i` → unit `in_ready_o` → `fpu_top.in_ready_o`**. A full pipeline whose result is taken in this cycle can take a new op in the same cycle, which keeps the throughput at 1 per cycle. The cost is that the core **must not** compute its `out_ready_i` from `in_ready_o`, or there would be a combinational loop. When the FPU is integrated, `out_ready_i` should come from the writeback/hazard logic, and `in_ready_o` should only feed the stall.

---

## 5. Output mux and `busy_o`

```
case (grant)                         // one-hot from the arbiter
    4'b0001: {result_o, status_o, tag_o} = fma
    4'b0010:                             = divsqrt
    4'b0100:                             = noncomp
    4'b1000:                             = conv
    default:                             = '0      // nothing valid
endcase

busy_o = |u_busy
```

- When nothing is granted, the outputs are driven to 0. That isn't needed for correctness (the core ignores them while `out_valid_o = 0`), but it makes waveforms easier to read and avoids X-propagation in simulation.
- `busy_o` is the OR of all the units' `busy_o`, so it's high while any instruction is anywhere inside the FPU. The core uses it to stall a read of `fflags`/`fcsr` until every in-flight op has reported its flags.

---

## 6. Flush across the FPU

`flush_i` is broadcast to every unit, and each one clears its own state:

| Unit | What flush clears | Op presented in the flush cycle |
|---|---|---|
| fma | all 4 pipeline registers (via `rst \| flush_i`) | not accepted (`in_ready_o` gated low) |
| divsqrt | FSM back to `IDLE`, from any state | dropped (FSM goes to `IDLE`, never reaches `DONE`) |
| noncomp | `valid_q` (flush has priority over load) | dropped |
| conv | `valid_s1`, `valid_s2` | dropped |

After one flush cycle, `busy_o = 0` and `out_valid_o = 0`, and the FPU can take new ops on the next cycle. `FlushAllUnits` checks this with all four units holding something at once.

---

## 7. FP register file (`rtl/fp_regfile.sv`)

The FPU itself has no registers for operands. The F extension needs a separate register file of 32 × 32-bit FP registers in the core, next to the integer one. Following the responsibilities split from stage 1, it lives in the core, not in `fpu_top`.

```
        addr1 ─►┐                  ┌─► RD1  (rs1)   ─┐
        addr2 ─►┤    reg_array     ├─► RD2  (rs2)   ─┼─► operands_i[0..2]
        addr3 ─►┤    [32] x 32     ├─► RD3  (rs3)   ─┘
addr4, WD4, WEN4 ─► write @ negedge ├─► fa0  (f10, for testbench / Vbuddy)
```

| Feature | Why |
|---|---|
| **3 read ports** (`RD1`–`RD3`) | the fused ops (`fmadd`, `fmsub`, `fnmsub`, `fnmadd`) read three sources rs1, rs2, rs3 in one go. The integer regfile only needs 2. |
| **`f0` is a normal register** | unlike `x0`, `f0` is not hardwired to zero in RISC-V; it can be written and read like any other register |
| **Asynchronous reads** | the decode stage reads operands within the same cycle, same as the integer regfile |
| **Write on the falling edge** | writeback happens in the first half of the cycle, so an instruction in decode can read the value written back in that same cycle. This removes the WB→D hazard without a bypass mux, the same technique as the integer regfile. |
| **`fa0` output** (f10) | `fa0` is the FP return-value register in the calling convention, so tests and Vbuddy can watch an FP program's result directly |

The write port takes the FPU's `result_o` when `tag_o` selects the FP regfile. For `CMP`, `CLASSIFY` and `F2I` it goes to the integer regfile instead (that's the regfile-select bit inside the tag).

---

## 8. Verification

Verilator + GoogleTest. All testbenches build with `-Wall`; `fpu_top` also builds with `--assert`.

```bash
cd tests/tb/fpu/fma && ./verify_fma_top.sh      # FMA regression incl. flush (section 2.1)
cd tests/tb/fpu     && ./verify_fpu_arbiter.sh
cd tests/tb/fpu     && ./verify_fpu_top.sh
cd tests/tb         && ./verify_fp_regfile.sh
```

### 8.1 What each level covers

The units' arithmetic was already verified exhaustively in stages 2–5 against host references (hundreds of thousands of random cases). So the stage 6 tests don't repeat that. They focus on **what is new at this level**: routing, handshakes, arbitration, flush and the regfile.

### 8.2 Arbiter (`fpu_arbiter_tb.cpp`)

| Test | Checks |
|---|---|
| `IdleGrantsNothing` | no valid → no grant, `out_valid_o = 0`, all `ready_o = 0` |
| `SingleRequester` | a lone requester is granted every cycle |
| `AllValidRotates` | all 4 valid: grants go 0 → 1 → 2 → 3 → 0 → 1 |
| `SkipsInvalid` | only units 0 and 2 valid: they alternate, 1 and 3 are skipped |
| `DropOutIsSkipped` | a unit that drops its valid before its turn is skipped, and the order carries on and wraps |
| `StallHoldsGrant` | with `out_ready_i = 0` the grant stays on the same unit until it transfers |
| `StallLocksAgainstNewRequester` | the stall lock from 4.5: a new requester earlier in the search order can't steal the grant mid-stall |
| `RandomAgainstModel` | **20,000** cycles against a C++ model of the same pointer rules. Units behave like real ones (once valid, they stay valid until their handshake). It also checks **fairness**: no waiting unit ever sees more than N − 1 = 3 other handshakes before its own. |

Every test checks `grant_o`, `out_valid_o` and `ready_o` (only the winner, and only when the core is ready) in every cycle.

![fpu_arbiter testbench passing (8 tests)](images/fpu_arbiter_verify_pass.png)

### 8.3 FPU top (`fpu_top_tb.cpp`)

| Test | Checks |
|---|---|
| `RouteFmaAdd`, `RouteFmaMul` | 1.5 + 2.25 = 3.75 and 1.5 × 1.5 = 2.25 through the FMA |
| `RouteDiv`, `RouteSqrt` | 6 / 3 = 2 and √4 = 2 through divsqrt |
| `RouteNoncomp` | `feq 2, 2` = 1 (funct3 passed on `rnd_mode_i`) |
| `RouteF2I`, `RouteI2F` | `fcvt.w.s 3.0` = 3 and `fcvt.s.w 5` = 5.0 |
| `InReadyPerUnit` | while a `DIV` is running, a second `DIV` sees `in_ready_o = 0`, but an `FADD` in the same cycle is accepted. The `FADD` result then **overtakes** the `DIV`, and the stalled `DIV` never appears. |
| `ArbitrationNoLoss` | the core blocks the output while one op goes into **each** of the four units. When all four are waiting, the output holds steady for 5 stalled cycles. Then all 4 results come out, each tag exactly once, with no extras, and the FPU ends idle. |
| `FlushAllUnits` | ops in all four units (some in flight, some finished and waiting) are flushed in one cycle: `busy_o` and `out_valid_o` drop, nothing comes out for 60 cycles, and a new op afterwards works |
| `FlushSameCycle` | an FMA op presented in the flush cycle isn't accepted and never comes out |

Each routing test also checks the result, status flags and tag, and that `busy_o` is 0 once the result is taken.

![fpu_top testbench passing (11 tests)](images/fpu_top_verify_pass.png)

### 8.4 FP register file (`fp_regfile_tb.cpp`)

| Test | Checks |
|---|---|
| `F0IsWritable` | `f0` holds a written value (it isn't hardwired to 0 like `x0`) |
| `WriteAllReadBackAllPorts` | every register written, then read back on all three ports |
| `ThreeIndependentReads` | three different addresses read in the same cycle |
| `NoWriteWhenDisabled` | `WEN4 = 0` leaves the register unchanged |
| `WriteOnlyTargetsAddr4` | a write changes only `addr4`, not its neighbours |
| `WriteVisibleInSameCycle` | nothing changes on the rising edge; the new value can be read after the falling edge of the **same** cycle (negedge write) |
| `Fa0TracksF10` | `fa0` follows f10 and ignores writes to other registers |
| `RandomAgainstModel` | **5,000** random 3-port reads and random (enabled / disabled) writes against a C++ array |

![fp_regfile testbench passing (8 tests)](images/fp_regfile_verify_pass.png)

---

## 9. Contract with the core

The FPU is now complete as a standalone block. To integrate it, the core has to do the following (the "core" column of the stage 1 table, made concrete):

| The core must… | Because |
|---|---|
| send only ops from `fpu_op`, and never `DYN` (replace funct3 = 111 with `frm`) | unknown ops stall (section 3), and the units have no `DYN` case |
| put the **raw funct3** on `rnd_mode_i` for `SGNJ`, `MINMAX`, `CMP`, `CLASSIFY` | noncomp reads the variant from it (stage 4) |
| set the int-regfile bit in `tag_i` for `CMP`, `CLASSIFY` and `F2I` | those results go to `x` registers, not `f` registers |
| read rs1 from the **integer** regfile for `I2F`, and pass it on `operands_i[0]` | `fcvt.s.w(u)` converts an integer register |
| keep `in_valid_i` and the inputs steady while `in_ready_o = 0` | standard valid/ready; the unit only captures on the handshake |
| not compute `out_ready_i` from `in_ready_o` | there's a combinational path from one to the other (section 4.6) |
| set scoreboard bits on the input handshake and clear them on the output handshake (by `tag_o`) | results from different units can come back out of order (e.g. `InReadyPerUnit`) |
| OR `status_o` into `fflags` on every output handshake, and stall `fflags`/`fcsr` reads while `busy_o` | flags arrive out of order but ORing doesn't depend on order; `busy_o` means some flags haven't arrived yet |
| assert `flush_i` only to squash wrong-path ops, and clear the scoreboard bits of those ops itself | the FPU drops them without producing a result, so there will be no output handshake to clear them |

---

## 10. Next steps

- **Make same-cycle flush behave the same everywhere.** Only the FMA drops `in_ready_o` during a flush. The other three units still report `in_ready_o = 1` and then drop the op. Either way the op disappears, so nothing wrong comes out. But the core sees a "handshake" for it in one case and not in the other, which matters if the core sets scoreboard bits on the handshake. The simplest fix is at the top: `in_ready_o = |(u_in_ready & sel) & ~flush_i`. `FlushSameCycle` should then be extended to all four units.
- **Integrate into the pipelined core:**
  - FP decode in the control unit (op / op_mod / rnd_mode / tag)
  - `fp_regfile` next to the integer regfile
  - `frm`/`fflags`/`fcsr` CSRs
  - the FPU in the execute stage
  - FP and FP↔int writeback paths
  - FP registers added to the hazard unit's scoreboard
- **End-to-end tests:** assembly programs using F instructions (dot products, `sqrt`, conversions) checked through `fa0` and the integer result register.

---

[Next: stage 7, Quartus synthesis →](../stage7_quartus_analysis/README.md)
