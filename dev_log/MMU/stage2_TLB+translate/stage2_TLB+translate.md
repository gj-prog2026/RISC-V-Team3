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

## 10. Contract with the core

To integrate the MMU, the core has to do the following:

| The core must… | Because |
|---|---|
| drive `satp_mode_i`/`satp_ppn_i` from `satp`, and `mprv_i`, `mpp_i`, `sum_i`, `mxr_i` from `mstatus` | these choose when and how to translate (sections 2 and 4) |
| clear `MPRV` on `mret`/`sret` to a mode below M | the RTL applies `MPRV` in any mode, and relies on the CSR logic for the spec rule |
| stall the fetch stage on `if_stall_o` and the memory stage on `mem_stall_o`, holding the VA and `mem_is_store_i` steady | the access is retried every cycle until it hits or faults |
| take a trap on `if_fault_o`/`mem_fault_o`, writing `cause` into `scause`/`mcause` and `tval` into `stval`/`mtval` | the OS needs the cause and the faulting VA |
| pulse `kill_i` on every pipeline flush, and `sfence_i` on `sfence.vma` | section 8 |
| give `ptw_mem_*` a path to memory | the walker reads PTEs through it |

---

## 11. Next steps

- **Data-side walk faults use the live store bit.** For a walker fault on the data side, `mmu_fault` uses `mem_is_store_i`, not the walker's saved `fault_is_store_o` (the `walk_is_store` wire in `mmu_top` is never used). This is correct as long as the memory stage holds its instruction while stalled, but using `walk_is_store` would remove that dependency.
- **Timing.** On a hit, the path is VA → 16 parallel 20-bit compares → priority mux → PA → cache, all in one cycle. If that's too long, a VIPT cache (indexed with `VA[11:0]`, which translation doesn't change) can do the TLB lookup in parallel with the cache lookup.
- **Integration:** `satp` and the `mstatus` fields in the CSR unit, the stall and kill signals in the hazard unit, the exception causes in the trap logic, and a shared memory port for the walker.
- **End-to-end tests:** a program that builds a page table in M-mode, turns on Sv32, drops to S/U-mode, and checks both normal accesses and the page-fault handler.
