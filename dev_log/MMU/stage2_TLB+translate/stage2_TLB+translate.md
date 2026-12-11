# Stage 2: TLBs, translation and `mmu_top`

Stage 1 built the page table walker. It can find a translation, but it needs several memory reads to do it. This stage adds everything around it that makes a complete MMU:

- **two TLBs** (instruction and data) that cache translations so most accesses don't walk,
- **when to translate** (privilege mode, `satp.MODE`, `mstatus.MPRV`),
- the **permission check** on every translated access,
- **forming the physical address**,
- an **arbiter** that shares the single walker between the two TLBs,
- **fault reporting** with the right RISC-V exception cause,
- **`mmu_top`**, which connects all of it.

> **Status:** done and verified. `mmu_tlb` passes 9/9 and `mmu_top` 18/18.

---

## 1. Overall structure

![MMU top structure](../mmu_top_structure.jpeg)

```
                     satp_mode_i, priv_i, mprv_i, mpp_i
                                  │
                         ┌────────▼─────────┐
                         │ mmu_translate_en │── if_en, mem_en, data_priv
                         └──────────────────┘

 FETCH SIDE
 if_va_i ─┬─► ITLB (16) ── hit, ppn, mega, perm ─┬─► mmu_perm_check ── i_perm_fault ──┐
          │                                      └─► mmu_pa_form ──────► if_pa_o      │
          │                                            └── i_pa_fault ────────────────┤
          │                                                                           │
 MEMORY SIDE                                                                          ▼
 mem_va_i ┬─► DTLB (16) ── hit, ppn, mega, perm ─┬─► mmu_perm_check ── d_perm_fault ─► mmu_fault ─► if_fault/cause/tval/stall
          │                                      └─► mmu_pa_form ──────► mem_pa_o      │           mem_fault/cause/tval/stall
          │                                            └── d_pa_fault ────────────────┤
          │                                                                           │
          │        i_miss, d_miss         req                                         │
          └──────────────────► mmu_walk_arb ───► ptw_top (stage 1) ── walk pf / af ───┘
                                                  │    ▲
                         refill (to ITLB or DTLB) ┘    └── ptw_mem_* ◄─► memory
```

| Module | Kind | Job |
|---|---|---|
| `mmu_translate_en` | comb | decide whether fetch and data accesses are translated, and at which privilege |
| `mmu_tlb` (×2) | seq + comb | 16-entry fully associative TLB: lookup every cycle, refill from the walker, flush on `sfence.vma` |
| `mmu_perm_check` (×2) | comb | check the TLB entry's bits against the access |
| `mmu_pa_form` (×2) | comb | build the 34-bit PA, and flag PAs that don't fit in 32 bits |
| `mmu_walk_arb` | comb | choose which miss goes to the walker |
| `ptw_top` | seq | the stage 1 walker |
| `mmu_fault` | comb | combine all fault sources into `fault`/`cause`/`tval`/`stall` for each side |

The ITLB and DTLB are separate because the fetch stage and the memory stage both need a translation **in the same cycle**. With one shared TLB, one of them would have to wait every time.

---

## 2. When to translate (`mmu_translate_en`)

```
data_priv = mprv_i ? mpp_i : priv_i
if_en     = satp_mode_i & (priv_i    is U or S)
mem_en    = satp_mode_i & (data_priv is U or S)
```

| Situation | Fetch | Loads/stores |
|---|---|---|
| `satp.MODE = Bare` (0) | not translated | not translated |
| M-mode, `MPRV = 0` | not translated | not translated |
| M-mode, `MPRV = 1`, `MPP = S/U` | not translated | translated **and checked as if in MPP** |
| S- or U-mode, `satp.MODE = Sv32` | translated | translated |

- **M-mode never translates its own accesses.** It runs on physical addresses.
- **MPRV** lets M-mode code (e.g. the SBI firmware) load and store through the page tables of S/U mode, using that mode's permissions. It applies to loads and stores only, never to fetches. That's why fetch uses `priv_i` but data uses `data_priv`.
- When translation is off, the PA is just the VA with two zero bits on top: `{2'b00, VA}`.

---

## 3. TLB (`mmu_tlb`)

### 3.1 Entries and lookup

Each of the 16 entries stores:

| Field | Width | From |
|---|---|---|
| `valid` | 1 | set on refill, cleared on flush/reset |
| `tag` | 20 | the VPN that was walked |
| `ppn` | 22 | the leaf PTE's PPN |
| `mega` | 1 | leaf was at level 1 (4 MiB megapage) |
| `perm` | 8 | `PTE[7:0]` = `D A G U X W R V` |

The lookup is **fully associative and combinational**: every entry compares its tag with the VPN in the same cycle.

```
match[i] = valid[i]
         & (tag[i][19:10] == vpn[19:10])                   // VPN[1] must match
         & (mega[i] | (tag[i][9:0] == vpn[9:0]))           // VPN[0] must match unless megapage
```

A megapage covers all 1024 values of `VPN[0]`, so for a megapage entry only `VPN[1]` is compared. One megapage entry covers 4 MiB, the same as 1024 normal entries.

### 3.2 Two matches: lowest index wins

Normally at most one entry matches. Two can match only if both a 4 KiB page and a megapage covering it were cached. That happens only if the OS changed the page table without an `sfence.vma`, which the spec leaves to software (the hardware may then use either translation). To keep the output predictable anyway, the **lowest-index match wins**. The priority loop counts down from the top, so the last assignment (the lowest index) is what's left in the outputs. Two tests check this in both orders (section 9.1).

### 3.3 Replacement: round-robin

On a refill, the entry at `rr_ptr` is written, and `rr_ptr` moves to the next entry (wrapping 15 → 0). When the TLB is full, this overwrites the oldest *filled* entry.

I chose round-robin over LRU because it needs only one 4-bit counter. True LRU over 16 entries needs ordering state for every entry, updated on every hit. For a small TLB, round-robin is a common, cheap choice.

Free (invalid) entries are not searched for first: after a flush, `rr_ptr` just carries on from where it was. Since all entries are invalid after a flush, it makes no difference which one is filled first.

### 3.4 Flush

`flush_i` (driven by `sfence.vma`) clears every `valid` bit in one cycle. Without ASIDs, flushing everything is the only safe thing to do.

**Flush beats refill in the same cycle.** A refill that arrives together with an `sfence.vma` belongs to a walk that read the *old* page table, so it may be stale. It is dropped (`do_refill = refill_i & ~flush_i`), and `rr_ptr` doesn't move. The walker is flushed by the same signal and also gates its `refill_o` with flush (stage 1, section 6.2), so both sides agree.

---

## 4. Permission check (`mmu_perm_check`)

The check runs on every **translated TLB hit** (`check_en_i = i_hit` / `d_hit`). The fetch side passes `priv_i`, `is_inst = 1`; the data side passes `data_priv` and `mem_is_store_i`.

![Encoding of PTE R/W/X fields (RISC-V privileged spec, Table 41)](images/riscv_vol2_12_perm_bits.png)

| Check | Faults when | Notes |
|---|---|---|
| **U bit** (`u_fault`) | U-mode access to a page with `U = 0` | user code can't touch kernel pages |
| | S-mode **fetch** from a page with `U = 1` | the kernel never executes user code, even with SUM |
| | S-mode load/store to a `U = 1` page while `SUM = 0` | `mstatus.SUM` ("permit Supervisor User Memory access") lets the kernel read/write user buffers on purpose, e.g. in `copy_from_user` |
| **R/W/X** (`rwx_fault`) | fetch and `X = 0` | |
| | load and not (`R = 1`, or `MXR = 1` and `X = 1`) | `mstatus.MXR` ("make executable readable") allows loads from execute-only pages |
| | store and `W = 0` | |
| **A/D** (`ad_fault`) | `A = 0` (any access), or store and `D = 0` | see below |

**A and D bits (Svade).** The spec lets hardware either set A/D itself (Svadu) or raise a page fault and let the OS set them (Svade). We do the second. The MMU then never writes to memory: the walker only reads PTEs, and there's no need for an atomic read-modify-write on the page table.

Fetch, load and store each get their own fault cause (section 7), so the OS knows exactly which access failed.

---

## 5. Forming the physical address (`mmu_pa_form`)

![Sv32 virtual address, physical address and page table entry formats (RISC-V privileged spec, Figures 65-67)](images/riscv_vol2_12_3_supervisor.png)

```
4 KiB page:  PA = {PPN[21:0],  VA[11:0]}        // replace VPN with PPN, keep the 12-bit offset
megapage:    PA = {PPN[21:10], VA[21:0]}        // keep VPN[0] + offset (22 bits) from the VA
bare / M:    PA = {2'b00,      VA[31:0]}
```

For a megapage, `PPN[0]` is ignored and `VA[21:12]` is used instead. That's why the walker faults on a megapage with `PPN[0] ≠ 0` (stage 1, section 5).

**PAs above 4 GiB.** Sv32 makes a 34-bit PA (16 GiB), but our system has a 32-bit physical address space. If a translated PA has `PA[33:32] ≠ 0`, it points at memory that doesn't exist, so `pa_fault_o` is raised. This is an **access fault**, not a page fault: the translation itself is legal, the physical address just isn't there. The fault is only used on a TLB hit (`i_pa_fault_raw & i_hit`), since the PPN outputs are meaningless on a miss.

---

## 6. Sharing the walker (`mmu_walk_arb`)

There's only one walker, but the ITLB and DTLB can miss in the same cycle.

```
req_valid_o    = ~walker_busy & (i_miss | d_miss)
req_vpn_o      = d_miss ? d_vpn : i_vpn
req_is_inst_o  = ~d_miss
req_is_store_o = d_miss & d_is_store
```

**The data miss goes first.** The load/store in the memory stage is older than the instruction being fetched, so in program order it must finish first. If it faults, the trap flushes the pipeline, and walking for the fetch would have been wasted memory reads. The fetch miss gets the walker as soon as the data walk is done (`DataMissWalkedBeforeFetchMiss` checks this).

A request is only issued while the walker is idle. The walker latches the VPN and access type on `start` (stage 1, section 7), so the arbiter's outputs are free to change during the walk. When the walk ends, `refill_is_inst` from the walker (not the arbiter) chooses which TLB is written.

---

## 7. Faults and stalls (`mmu_fault`)

### 7.1 Exception causes

| | Instruction fetch | Load | Store/AMO |
|---|---|---|---|
| **Page fault** | 12 | 13 | 15 |
| **Access fault** | 1 | 5 | 7 |

Where each fault comes from:

| Source | Kind | Side |
|---|---|---|
| `mmu_perm_check` (on a hit) | page fault | its own side |
| `mmu_pa_form` PA ≥ 4 GiB (on a hit) | access fault | its own side |
| walker `page_fault_o` | page fault | `walk_is_inst ? fetch : data` |
| walker `access_fault_o` (bus error on a PTE read) | access fault | `walk_is_inst ? fetch : data` |

```
if_cause  = i_pf ? 12 : 1
mem_cause = d_pf ? (store ? 15 : 13) : (store ? 7 : 5)
tval      = the faulting VA (if_va_i / mem_va_i)
```

If a page fault and an access fault are both present, the page fault wins. This follows the spec's exception priority, where the page fault is listed above the access fault for the same access. `tval` carries the faulting VA, which the OS reads from `stval`/`mtval` to find the page.

### 7.2 Stalls

```
if_stall_o  = i_miss & ~if_fault_o
mem_stall_o = d_miss & ~mem_fault_o
```

A stage stalls while its TLB misses. The sequence for one access is:

1. **Miss:** stall, the arbiter starts a walk.
2. **Walk succeeds:** the TLB is refilled. In the next cycle the same access **hits**, the stall drops, and the PA (or a permission fault) comes out.
3. **Walk fails:** in the cycle the walker pulses its fault, the stall drops and the fault is reported instead.

A failed walk doesn't write the TLB, so if the access is tried again (e.g. after the OS fixes the PTE), it walks again and sees the new PTE.

---

## 8. `kill_i` and `sfence_i`

| Signal | Comes from | Walker | TLBs |
|---|---|---|---|
| `kill_i` | pipeline flush (branch mispredict, trap, ...) | aborted | **kept** |
| `sfence_i` | `sfence.vma` | aborted | **cleared** |

- **Why `kill_i` aborts the walk.** The access that missed may be on the wrong path. Finishing the walk would waste memory reads, and if it faulted, the MMU would report a fault for an instruction that no longer exists.
- **Why `kill_i` keeps the TLBs.** The entries are still correct translations of the current page table, and throwing them away would only cause extra walks.
- **`sfence.vma`** means the OS has changed the page table, so cached entries may be wrong and everything is cleared.

The walker's `flush_i` is `sfence_i | kill_i`. The TLBs' `flush_i` is only `sfence_i`. `SfenceClearsTlbKillDoesNot` checks the difference by counting PTE reads.

---

## 9. Verification

Verilator + GoogleTest, built with `-Wall --assert`.

```bash
cd tests/tb/mmu && ./verify_mmu_tlb.sh
cd tests/tb/mmu && ./verify_mmu_top.sh
```

### 9.1 TLB (`mmu_tlb_tb.cpp`)

| Test | Checks |
|---|---|
| `MissAfterReset` | nothing hits after reset |
| `Refill4KiBHitsOnlyItsOwnPage` | a 4 KiB entry hits its own VPN with the right PPN/perm, but not a neighbour with the same `VPN[1]` or the same `VPN[0]` |
| `MegapageCoversEveryVpn0` | a megapage hits for `VPN[0]` = 0, 1, `0x155` and `0x3FF`, and not for the next `VPN[1]` |
| `RoundRobinOverwritesOldestWhenFull` | 16 refills fill all slots. The 17th overwrites slot 0 only; the other 15 still hit. |
| `FlushClearsEverything` | after a flush, nothing hits (including inside a megapage), and refills work again |
| `FlushBeatsRefillInSameCycle` | a refill in the flush cycle is dropped, and older entries are flushed too |
| `LowestIndexWinsMegapageFirst` | megapage in slot 0, a 4 KiB page inside it in slot 1: the megapage is returned |
| `LowestIndexWins4KiBFirst` | the opposite order: the 4 KiB entry is returned for its page, and the megapage still covers the other pages |
| `RandomAgainstModel` | **50,000** random lookups, refills (some megapages, some with a flush in the same cycle) and flushes, against a C++ model with the same round-robin and lowest-index rules. VPNs come from a small range so there are many hits and overlaps. |

![mmu_tlb testbench passing (9 tests)](images/verify_mmu_tlb_pass.png)

### 9.2 Testbench page table for `mmu_top`

The `mmu_top` testbench uses the same memory model as stage 1 (one read at a time, configurable latency, an optional error address), and extends its page table with one level-0 page for each permission case. The root is at `satp.PPN = 0x80000`, and the core starts in S-mode with Sv32 on.

| VA | PTE | Page |
|---|---|---|
| `0x00403xxx` | PPN `0x80010`, D A W R | kernel read/write |
| `0x00404xxx` | pointer at level 0 | invalid (page fault) |
| `0x00406xxx` | PPN `0x80020`, D A **U** W R | user read/write |
| `0x00407xxx` | PPN `0x80030`, A R | read-only |
| `0x00408xxx` | PPN `0x80040`, D W R, **A = 0** | not yet accessed |
| `0x00409xxx` | PPN `0x300050`, D A W R | PA `0x3_0005_0000`, above 4 GiB |
| `0x0040Axxx` | PPN `0x80060`, A **X** R | kernel code |
| `0x008xxxxx` | megapage PPN `0x80400`, A X R | 4 MiB |
| `0x00Cxxxxx` | megapage PPN `0x80401` | misaligned |
| `0x010xxxxx` | (absent) | V = 0 |

### 9.3 MMU top (`mmu_top_tb.cpp`)

| Test | Checks |
|---|---|
| `BareModeBypass` | `satp.MODE = 0`: PA = VA, no PTE reads |
| `MModeBypass` | M-mode fetch: PA = VA, no PTE reads |
| `LoadWalksThenHits` | first load walks (2 PTE reads) and gives PA `0x0_8001_0ABC`. A second load to the same page hits: no new reads. |
| `MegapageLoad` | VA `0x00805ABC` → PA `0x0_8040_5ABC` with a single PTE read |
| `FetchFromExecutablePage` | fetch from the X page gives the right PA |
| `FetchFromNonExecutablePageFaults12` | fetch from a page with X = 0 → cause 12, `tval` = VA |
| `StoreToReadOnlyFaults15` | store to the read-only page → cause 15 |
| `SupervisorUserPageNeedsSum` | S-mode load from a U page: cause 13 with `SUM = 0`, allowed with `SUM = 1` |
| `UserModeKernelPageFaults` | U-mode load from a kernel page → cause 13 |
| `AccessedBitClearFaultsSvade` | load from a page with A = 0 → cause 13 |
| `InvalidPteLoadAndStoreCauses` | V = 0: a load gives cause 13 and a store cause 15 (walker faults use the access type) |
| `MisalignedMegapageFaults` | misaligned megapage → cause 13 |
| `PhysicalAddressAbove32BitsAccessFault5` | PA above 4 GiB → **access** fault, cause 5 |
| `WalkReadErrorAccessFaults` | bus error on a PTE read: cause 5 for a load, cause 1 for a fetch |
| `MprvTranslatesDataNotFetch` | M-mode with `MPRV = 1`, `MPP = S`: the load is translated, the fetch to the same VA isn't |
| `SfenceClearsTlbKillDoesNot` | after `kill_i` the same access still hits (no new reads); after `sfence_i` it walks again (2 more reads) |
| `KillMidWalkThenRetrySucceeds` | with a 5-cycle memory, `kill_i` during a walk: no fault comes out for 20 cycles, and the retried access gets the right PA |
| `DataMissWalkedBeforeFetchMiss` | fetch and load miss in the same cycle: the first PTE read is the load's, and both end with the right PA |

![mmu_top testbench passing (18 tests)](images/mmu_top_verify_pass.png)

---

## 10. Integration plan

The MMU is verified on its own, but the core (`rtl/top.sv`) has nothing for it to plug into yet:

- **no CSRs and no privilege mode.** The control unit treats `ecall`/`ebreak`/`fence` as NOPs and has no SYSTEM decode.
- **no traps.** Exceptions have nowhere to go.
- **no memory port for the walker.** Only the data cache talks to `tw4_main_memory`.

This section lists what has to be added, where it connects in the current RTL, and in what order. Everything here is a plan: none of it is implemented yet.

### 10.1 Order of work

Each step can be tested before the next one starts:

| Step | What | Test before moving on |
|---|---|---|
| 1 | memory bridge: walker ↔ `tw4_main_memory`, shared with the data cache (10.2) | `ptw_top` + bridge + real memory: walks still give the stage 1 results, also while the cache is filling |
| 2 | CSR unit + privilege register + Zicsr decode (10.3) | M-mode programs that read/write CSRs; existing programs still pass |
| 3 | trap path: exceptions carried down the pipeline, taken in M; `mret`/`sret` (10.4) | `ecall` from M → handler → `mret` back |
| 4 | `mmu_top` in `top.sv` + hazard unit changes (10.5–10.7) | with `satp.MODE = 0` everything behaves exactly as before (bare mode bypass) |
| 5 | `sfence.vma` in `rtl/smode/sfence_unit.sv` (10.8) | change a PTE, `sfence.vma`, check the new mapping is used |
| 6 | end-to-end Sv32 programs (10.9) | |

### 10.2 Walker memory port (bridge to `tw4_main_memory`)

**The walker can read main memory directly.** The data cache is write-through (Cache_LSU log), so every PTE the OS writes with a store is already in main memory. If the cache is ever changed to write-back, the walker would have to read through the cache instead, or it could see stale PTEs.

**The handshakes don't match.** `tw4_main_memory` wants `MemReq`/`MemAddr` held until `MemReady`, which comes one cycle later with `MemRData`. The walker drops `mem_req_o` as soon as `mem_ready_i` accepts the read, then waits for `mem_rvalid_i`. A small bridge (new module, e.g. `ptw_mem_bridge`) fixes this and shares the memory with the cache:

```
// accept a PTE read only when nothing else is using memory
ptw_mem_ready_i  = ~ptw_pending & ~cache_MemReq

on (ptw_mem_req_o & ptw_mem_ready_i):  ptw_pending <= 1;  ptw_addr_q <= ptw_mem_addr_o[31:0]
on (ptw_pending & MemReady):           ptw_pending <= 0

MemReq           = cache_MemReq | ptw_pending
MemAddr          = ptw_pending ? ptw_addr_q : cache_MemAddr
MemWr            = ptw_pending ? 0          : cache_MemWr
ptw_mem_rvalid_i = ptw_pending & MemReady
ptw_mem_rdata_i  = MemRData
cache_MemReady   = MemReady & ~ptw_pending      // the cache must not see the walker's response
```

- **No interleaving.** The cache holds `MemReq` high for its whole transaction (all 4 beats of a `READ_MISS`, or a `WRITE`), so the walker is never accepted in the middle of one. If the cache raises `MemReq` while a PTE read is pending, it simply waits one more cycle.
- **`ptw_mem_err_i`.** A PTE address with `[33:32] ≠ 0` can't exist in our memory. The bridge should not send it to memory. Instead it answers by itself one cycle later with `rvalid = 1, err = 1`, so the walker reports an access fault. Note that `tw4_main_memory` only decodes `MemAddr[16:2]` (128 KiB), so other addresses silently alias. Once there's a memory map, out-of-range addresses should also give `err`.
- **`DATA_CACHE = 0` build.** `data_mem` has no request/ready port, so the walker has nothing to connect to. The simplest option is to support the MMU only in the cache build at first.

### 10.3 CSR unit and privilege

New module (e.g. `rtl/smode/csr_unit.sv`) holding the privilege mode and the CSRs the MMU and traps need. Interrupts are out of scope.

| CSR | Addr | Fields used | Goes to |
|---|---|---|---|
| `satp` | `0x180` | `MODE` [31], `PPN` [21:0]. `ASID` [30:22] is read-only 0 (allowed, since it's WARL, and our TLB has no ASIDs). | `satp_mode_i`, `satp_ppn_i` |
| `mstatus` | `0x300` | `SPP` [8], `MPP` [12:11], `MPRV` [17], `SUM` [18], `MXR` [19] | `mpp_i`, `mprv_i`, `sum_i`, `mxr_i` |
| `sstatus` | `0x100` | view of `SPP`, `SUM`, `MXR` only | (same register as `mstatus`) |
| `medeleg` | `0x302` | bits 12, 13, 15 (page faults), 8 (`ecall` from U) | trap logic: hand these to S-mode |
| `mtvec` / `stvec` | `0x305` / `0x105` | trap handler address | PC on a trap |
| `mepc` / `sepc` | `0x341` / `0x141` | PC of the trapping instruction | PC on `mret` / `sret` |
| `mcause` / `scause` | `0x342` / `0x142` | `if_cause_o` / `mem_cause_o` | |
| `mtval` / `stval` | `0x343` / `0x143` | `if_tval_o` / `mem_tval_o` | |
| `priv` (not a CSR) | | 2-bit register, reset to M | `priv_i` |

- **Decode.** Add opcode `1110011` (SYSTEM) to `control_unit`: `csrrw/s/c` and their immediate forms, `ecall`, `mret`, `sret`, `sfence.vma`.
- **Execute CSR instructions in M.** Then every older instruction has already passed M (so it can't trap any more), and the CSR write happens in program order.
- **CSR read data** needs a 4th input on `resultmux` (`ResultSrc = 11`). Because the value only exists in M, the hazard unit must treat a CSR read like a load: add `ResultSrc_E == 2'b11` to the `load_use` check. Otherwise the M→E forward would pass `ALUResult_M`, which is wrong.

### 10.4 Trap path

**Carry exceptions with the instruction.** Add `Exc`, `ExcCause[4:0]` and `ExcTval[31:0]` to `pipe_FD`, `pipe_DE` and `pipe_EM`.

- In F, `if_fault_o` sets them, and `Instr_F` is replaced by a NOP (`0x00000013`), so the faulting fetch does nothing on its way down.
- In D, `ecall` sets them (cause 8/9/11 depending on `priv`).
- In M, `mem_fault_o` sets them (a fetch-faulted NOP never accesses memory, so the two can't happen together).

**Take the trap in M** (`exc_M = Exc_M | mem_fault_o`). M is the oldest stage that can still raise an exception, so this keeps traps precise. On `exc_M`:

```
to S if (priv != M) & medeleg[cause], else to M
  xepc   <= PCPlus4_M - 4          // or add PC_M to pipe_EM
  xcause <= cause;  xtval <= tval
  xPP    <= priv;   priv  <= target mode
  PC     <= xtvec
mret: priv <= MPP;  MPP <= U;  if (MPP != M) MPRV <= 0;  PC <= mepc
sret: priv <= SPP;  SPP <= U;  MPRV <= 0;               PC <= sepc
```

The `MPRV` clearing on `mret`/`sret` is required by the spec, and `mmu_translate_en` relies on it. It applies `MPRV` in any mode (section 2).

**New PC source.** `pc_mux` uses only 3 of its 4 cases. Use `PCsrc = 2'b11` for an M-stage redirect (`xtvec`, `xepc` or `PCPlus4_M`, see 10.8), and give it priority over the E-stage branch, because the M-stage instruction is older:

```
PCsrc_F = redirect_M ? 2'b11 : PCSrc_E
```

### 10.5 Fetch side

| `mmu_top` port | Connect to |
|---|---|
| `if_req_i` | `1'b1` (the core fetches every cycle) |
| `if_va_i` | `PC_F` |
| `if_pa_o` | `instr_mem` address, instead of `PC` |
| `if_fault_o`, `if_cause_o`, `if_tval_o` | `pipe_FD` exception fields (10.4) |
| `if_stall_o` | hazard unit (10.7) |

**Caveat with the current instruction memory.** `instr_mem` is a 512-byte ROM indexed by `addr[8:0]`, and translation never changes bits `[11:0]`. So with this ROM, `if_pa_o` reads **exactly the same instruction** as `PC_F` would. Fetch translation will only produce stalls and faults, and never actually redirect the fetch. It becomes meaningful once instructions come from a larger memory (or the same memory as data).

### 10.6 Memory side

| `mmu_top` port | Connect to |
|---|---|
| `mem_req_i` | `(ResultSrc_M == 2'b01) \| MemWrite_M` (loads and stores) |
| `mem_va_i` | `ALUResult_M` |
| `mem_is_store_i` | `MemWrite_M` |
| `mem_pa_o[31:0]` | `tw4_cache_top.ALUResult`, instead of `ALUResult_M` |
| `mem_fault_o`, `mem_cause_o`, `mem_tval_o` | trap logic (10.4) |
| `mem_stall_o` | hazard unit (10.7) |

**The cache must not see an access that missed or faulted.** On a TLB miss, `mem_pa_o` is built from whatever the TLB outputs, which is garbage. A faulting store must not reach memory at all. So gate both cache requests:

```
MemRead_cache  = (ResultSrc_M == 2'b01) & ~mem_stall_o & ~mem_fault_o
MemWrite_cache = MemWrite_M             & ~mem_stall_o & ~mem_fault_o
```

The LSU still works unchanged: it uses `Addr[1:0]` for the byte offset, and translation keeps those bits.

### 10.7 Hazard unit changes

Two new inputs, `if_stall_o` and `mem_stall_o`, and one new input from the trap logic, `redirect_M` (exception, `mret`/`sret`, `sfence.vma`, or a write to a CSR that changes translation). The equations below change the current ones as little as possible:

```
MemStall     = CacheStall | mem_stall_o           // freezes the whole pipeline, like a cache miss now
redirect_any = redirect | redirect_M              // redirect = branch/jump taken in E (as now)

Stall_F = MemStall | ((load_use | if_stall_o) & ~redirect_any)
Stall_D = MemStall | (load_use & ~redirect_any)
Stall_E = Stall_M = Stall_W = MemStall
Flush_D = ~MemStall & (redirect_any | (if_stall_o & ~load_use))
Flush_E = ~MemStall & (redirect_any | load_use)
Flush_M = ~MemStall & redirect_M                  // new: pipe_EM.clr (kills the instruction in E)
Flush_W = ~MemStall & exc_M                       // new: pipe_MW.clr (the faulting instruction must not write back)
kill_i  = ~MemStall & redirect_any                // to mmu_top
```

What each change does:

- **ITLB miss (`if_stall_o`)**: only F waits. `Stall_D` no longer follows `Stall_F`, and D gets a bubble instead (`Flush_D`), so older instructions keep moving and can finish. If a load-use stall happens at the same time, D must hold its instruction instead, hence `& ~load_use`.
- **DTLB miss (`mem_stall_o`)**: handled exactly like `CacheStall`. Everything is frozen, which keeps the VA and `mem_is_store_i` steady for the MMU while it walks.
- **A redirect wins over an ITLB stall.** If a branch is taken (or a trap happens) while F is waiting for a walk, the PC must still update (`& ~redirect_any` in `Stall_F`). `kill_i` aborts the walk for the wrong-path fetch.
- **`kill_i` must never abort a data walk.** A data walk only runs while `mem_stall_o = 1`, and then `MemStall` blocks `kill_i`. That is why `kill_i` uses the same `~MemStall` gate as the flushes.
- **A fetch fault can be lost, and that's fine.** `if_fault_o` is a one-cycle pulse. If `Stall_D` is high in that cycle (load-use or `MemStall`), it isn't captured. The ITLB still misses, so the walker simply walks again and reports the fault again.

### 10.8 `sfence.vma` and CSR writes that change translation (`sfence_unit.sv`)

- **When the instruction reaches M** (and `~MemStall`), pulse `sfence_i` for one cycle. That clears both TLBs and aborts any walk. All older stores have finished by then (write-through, and M waits for `CacheStall`), so the walker will see the new PTEs.
- **Redirect to `PCPlus4_M` and flush F/D/E** (`redirect_M`). The younger instructions were fetched, and maybe translated, using the old TLB contents.
- **Writes to `satp`, `mstatus` or `sstatus`** need the same flush and redirect, because the instructions behind them were fetched with the old mode/privilege bits. They don't need `sfence_i`: the spec leaves clearing stale translations to an explicit `sfence.vma`.

### 10.9 End-to-end tests

Assembly programs run through `top`:

1. **M-mode setup**: build a 2-level page table in data memory, set `mtvec`/`stvec` and `medeleg`, write `satp` with `MODE = 1`.
2. **`mret` to S-mode**: loads/stores through 4 KiB pages and megapages, result in `a0`.
3. **Faults**: a load from an unmapped page traps to the S-mode handler. The handler checks `scause = 13` and `stval`, maps the page, runs `sfence.vma`, and `sret`s to retry the load.
4. **U-mode**: access to a kernel page faults; S-mode access to a user page works only with `SUM = 1`.
5. **A/D**: a page with `A = 0` faults (Svade), the handler sets A, and the retry works.

---

## 11. Other next steps

- **Data-side walk faults use the live store bit.** For a walker fault on the data side, `mmu_fault` uses `mem_is_store_i`, not the walker's saved `fault_is_store_o` (the `walk_is_store` wire in `mmu_top` is never used). This is correct because `MemStall` holds the memory stage while the walk runs (10.7), but using `walk_is_store` would remove that dependency.
- **Timing.** The DTLB now sits between `ALUResult_M` and the cache: VA → 16 parallel 20-bit compares → priority mux → PA → cache, all in one cycle. If that's too long for Quartus, a VIPT cache (indexed with `VA[11:0]`, which translation doesn't change) can do the TLB lookup in parallel with the cache lookup.
- **FP loads/stores.** When `flw`/`fsw` are added with the FPU, they use the same data-side connection as integer loads/stores (`mem_req_i`, `mem_is_store_i`).
