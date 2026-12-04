# Stage 1: Page table walker (PTW)

The MMU turns the **virtual addresses** (VAs) that programs use into **physical addresses** (PAs) when paging is on. We use **Sv32**, the RV32 paging scheme. The MMU is built in two stages:

- **Stage 1 (this page):** the **page table walker**, the hardware that reads the page tables from memory when the TLB doesn't hold a translation.
- **Stage 2:** the TLBs, permission checks, fault reporting and `mmu_top`, which uses the walker from this stage.

> **Status:** done and verified. `ptw_top` passes 9/9.

---

## 1. Background: Sv32 in short

The relevant formats from the RISC-V privileged spec (Vol. II, Sv32 section):

![Sv32 virtual address, physical address and page table entry formats (RISC-V privileged spec, Figures 65-67)](../stage2_TLB+translate/images/riscv_vol2_12_3_supervisor.png)

| Format | Fields |
|---|---|
| **VA** (32 bits) | `VPN[1]` (10) \| `VPN[0]` (10) \| page offset (12) |
| **PA** (34 bits) | `PPN[1]` (12) \| `PPN[0]` (10) \| page offset (12) |
| **PTE** (32 bits) | `PPN[1]` (12) \| `PPN[0]` (10) \| RSW (2) \| `D A G U X W R V` |

**Page table entry (PTE) bits:**

| Bit | Name | Meaning |
|---|---|---|
| 0 | V | valid |
| 1 | R | readable |
| 2 | W | writable |
| 3 | X | executable |
| 4 | U | accessible from user mode |
| 5 | G | global mapping (only matters with ASIDs, which we don't use) |
| 6 | A | accessed |
| 7 | D | dirty (written) |

**The page table is a 2-level tree.** Each table is exactly one 4 KiB page holding 1024 PTEs of 4 bytes each. `satp.PPN` points at the root table.

```
satp.PPN ──► root table (level 1)                 level-0 table
             entry [VPN[1]] ──── pointer ───────► entry [VPN[0]] ──── leaf ──► PPN of a 4 KiB page
                           └──── leaf ──► PPN of a 4 MiB megapage
```

1. Read the root table at index `VPN[1]`.
2. If that PTE is a **leaf**, the walk is done and the page is a 4 MiB **megapage**.
3. If it is a **pointer**, read the level-0 table it points to, at index `VPN[0]`. That PTE must be a leaf (a normal 4 KiB page).

Whether a PTE is a pointer or a leaf depends on R, W and X:

![Encoding of PTE R/W/X fields (RISC-V privileged spec, Table 41)](../stage2_TLB+translate/images/riscv_vol2_12_perm_bits.png)

R = W = X = 0 means a pointer. Anything else is a leaf, except the two "reserved" encodings (W = 1 with R = 0), which cause a page fault.

---

## 2. Structure

The walker is split into two sequential and two combinational modules:

| Module | Kind | Job |
|---|---|---|
| `ptw_fsm` | sequential | controls the walk: when to read memory, when to go down a level, when to finish or fault |
| `ptw_regs` | sequential | holds the walk's state: the VPN, the access type, the current level and the last PTE read |
| `ptw_addr` | combinational | computes the address of the PTE to read |
| `pte_decode` | combinational | looks at the PTE and says pointer, leaf or fault |
| `ptw_top` | wrapper | connects the four and exposes the refill/fault outputs |

```
 req_valid_i ─────────────────────────────►┌──────────┐── mem_req_o ───────────────► memory
 flush_i ─────────────────────────────────►│ ptw_fsm  │◄─ mem_ready_i, mem_rvalid_i, mem_err_i
                                           │          │── refill_o, page_fault_o, access_fault_o, busy_o
                                           └──────────┘
                                   start, pte_load, descend │     ▲ is_ptr, is_leaf, fault
                                                            ▼     │
 req_vpn_i, req_is_inst_i, ─────────────►┌──────────┐  pte  ┌────────────┐
 req_is_store_i                          │ ptw_regs │──────►│ pte_decode │── ppn, mega ──► refill_*_o
 mem_rdata_i ───────────────────────────►│          │       └────────────┘
                                         └──────────┘
                                       vpn, level │  pte[31:10]
                                                  ▼
 satp_ppn_i ─────────────────────────────►┌──────────┐
                                          │ ptw_addr │── mem_addr_o (34 bits) ──► memory
                                          └──────────┘
```

---

## 3. Interface (`ptw_top`)

| Port | Width | Dir | Meaning |
|---|---|---|---|
| `req_valid_i` | 1 | in | a TLB missed and needs a walk (only looked at while idle) |
| `req_vpn_i` | 20 | in | VPN of the address that missed (`VA[31:12]`) |
| `req_is_inst_i` | 1 | in | the miss came from the ITLB (instruction fetch) |
| `req_is_store_i` | 1 | in | the access is a store/AMO (needed later for the fault cause) |
| `flush_i` | 1 | in | abort the walk (`sfence.vma` or pipeline flush) |
| `satp_ppn_i` | 22 | in | PPN of the root page table, from `satp` |
| `mem_req_o` / `mem_ready_i` | 1 / 1 | out / in | request handshake for one PTE read |
| `mem_addr_o` | 34 | out | physical address of the PTE |
| `mem_rvalid_i` / `mem_rdata_i` / `mem_err_i` | 1 / 32 / 1 | in | read response (data, or a bus error) |
| `busy_o` | 1 | out | the walker is not idle |
| `refill_o` | 1 | out | one-cycle pulse: walk succeeded, write the TLB |
| `refill_is_inst_o` | 1 | out | which TLB to write (1 = ITLB, 0 = DTLB) |
| `refill_vpn_o` / `refill_ppn_o` | 20 / 22 | out | the translation found |
| `refill_mega_o` | 1 | out | the leaf was at level 1 (4 MiB megapage) |
| `refill_perm_o` | 8 | out | `PTE[7:0]` (`D A G U X W R V`), checked later by the TLB side |
| `page_fault_o` / `access_fault_o` | 1 / 1 | out | one-cycle pulse: walk failed |
| `fault_is_inst_o` / `fault_is_store_o` | 1 / 1 | out | the access type of the failed walk, for the fault cause |

---

## 4. PTE address (`ptw_addr`)

The address of a PTE is "start of the table + index × 4":

```
level 1:  base = satp.PPN     index = VPN[1]
level 0:  base = PTE.PPN      index = VPN[0]

address = base × 4096 + index × 4
        = base × 2^12 + index × 2^2
        = {base, index, 2'b00}          // 22 + 10 + 2 = 34 bits
```

Both terms are already aligned to powers of two that don't overlap (the index × 4 is at most 4092 < 4096), so the "addition" is just a **concatenation**. No adder is needed.

**Example** (the root table is at `satp.PPN = 0x80000`, VA `0x00403xxx` so `VPN[1] = 0x001`, `VPN[0] = 0x003`):

| Level | Base | Index | Address |
|---|---|---|---|
| 1 | `0x80000` (satp) | `0x001` | `0x0_8000_0004` |
| 0 | `0x80001` (from the pointer PTE) | `0x003` | `0x0_8000_100C` |

---

## 5. PTE decode (`pte_decode`)

First, the PTE is sorted by its shape:

```
pointer shape = V & ~R & ~W & ~X
leaf shape    = V & (R | X) & ~(W & ~R)
```

Then the fault cases from the spec's walk algorithm are checked:

| Fault | Condition | Why |
|---|---|---|
| invalid | `V = 0`, or `W = 1` with `R = 0` | not a mapping, or one of the reserved R/W/X encodings |
| reserved bits | pointer with D, A or U set | the spec reserves D/A/U in non-leaf PTEs. Software must keep them 0, and a walk that finds them set raises a page fault. |
| pointer at level 0 | pointer shape while `level = 0` | there is no level below 0 |
| misaligned megapage | leaf at level 1 with `PPN[0] ≠ 0` | a 4 MiB page must start on a 4 MiB boundary, so the low 10 PPN bits must be 0 |

```
fault_o   = invalid | reserved | ptr_at_lev0 | misaligned
is_ptr_o  = pointer shape & ~fault_o
is_leaf_o = leaf shape    & ~fault_o
mega_o    = is_leaf_o & level        // leaf at level 1
```

Exactly one of `fault_o`, `is_ptr_o` and `is_leaf_o` is 1 for any PTE, so the FSM never gets stuck in `CHECK`.

**What is *not* checked here.** The walker does not compare the permissions (R/W/X/U) or the A/D bits with the access. A successful walk always refills the TLB, the stalled access then retries and hits, and stage 2 checks the permissions on the hit. That way there is only **one** permission checker per TLB, used for every access, whether it just walked or not.

The **G bit** is ignored. We don't use ASIDs, so `sfence.vma` always clears the whole TLB (stage 2), and "global" mappings make no difference.

---

## 6. Walk FSM (`ptw_fsm`)

| State | What happens | Next state |
|---|---|---|
| `IDLE` | wait for `req_valid_i`; when it arrives, pulse `start_o` to latch the request | `REQ` |
| `REQ` | hold `mem_req_o` until memory accepts | `WAIT` on `mem_ready_i` |
| `WAIT` | wait for the response. On a good response, pulse `pte_load_o` to store the PTE | `CHECK` on data, `AF` on `mem_err_i` |
| `CHECK` | decode the stored PTE | `REQ` again (pointer, pulse `descend_o`), `DONE` (leaf) or `PF` (fault) |
| `DONE` | pulse `refill_o` | `IDLE` |
| `PF` | pulse `page_fault_o` | `IDLE` |
| `AF` | pulse `access_fault_o` | `IDLE` |
| `DRAIN` | a flush arrived while a read was in flight: wait for its response and throw it away | `IDLE` on `mem_rvalid_i` |

```
        req_valid_i                  mem_ready_i
 IDLE ─────────────► REQ ─────────────────────────► WAIT ──── rvalid & err ───► AF ──► IDLE
  ▲                   ▲                              │
  │                   │ pointer (descend)            │ rvalid
  │                   └──────────────────────────── CHECK ──── fault ─────────► PF ──► IDLE
  │                                                  │
  └──────────────────────────────────────────────── DONE ◄──── leaf
```

`busy_o` is simply `state != IDLE`.

### 6.1 Why `DRAIN` is needed

The memory has at most one read outstanding, and it always answers a read it has accepted. If a flush arrives in `WAIT`, the walker can't just go to `IDLE`: the old response would still arrive a few cycles later. If a new walk had started in the meantime, the walker would take that stale data as the PTE for the new walk and build a wrong translation.

So a flush in `WAIT` goes to `DRAIN`, which waits for the response and ignores it. If the response arrives in the same cycle as the flush, there is nothing left to wait for, so the FSM goes straight to `IDLE`. A flush in `REQ` or `CHECK` goes straight to `IDLE`, because no read is in flight there.

### 6.2 Flush gating on the outputs

In every state, the outputs that change something outside the walker (`mem_req_o`, `pte_load_o`, `descend_o`, `refill_o`, `page_fault_o`, `access_fault_o`) are gated with `~flush_i`. If the flush arrives in the very cycle the walk finishes, it wins: no TLB refill and no fault is reported for an access that the pipeline has just thrown away.

---

## 7. Walk registers (`ptw_regs`)

| Field | Loaded when | Why it's stored |
|---|---|---|
| `vpn`, `is_inst`, `is_store` | `start` (walk begins) | the request inputs come from the pipeline and may change during the walk. The walker needs them until the refill/fault at the end. |
| `level` | set to 1 on `start`, cleared on `descend` | chooses the base/index in `ptw_addr` and the checks in `pte_decode` |
| `pte` | `pte_load` (good memory response) | `mem_rvalid_i`/`mem_rdata_i` are only valid for one cycle. The PTE is decoded in the next cycle (`CHECK`), so it has to be held. |

Registering the PTE also splits the path **memory data → decode → FSM next state** at a flip-flop. Memory read data usually arrives late in the cycle, so it shouldn't have to go through the decode logic in the same cycle.

---

## 8. Example walk

VA `0x00403ABC` (`VPN = 0x00403`) with the page table from the testbench (section 9):

| State | What happens |
|---|---|
| `IDLE` | request arrives: latch VPN `0x00403`, `level ← 1` |
| `REQ` → `WAIT` | read `0x0_8000_0004` (root table, index 1) |
| `CHECK` | PTE `0x20000401`: pointer to PPN `0x80001`, so `descend` (`level ← 0`) |
| `REQ` → `WAIT` | read `0x0_8000_100C` (level-0 table, index 3) |
| `CHECK` | PTE `0x200040C7`: leaf, PPN `0x80010`, perm `0xC7` (D A W R V) |
| `DONE` | `refill_o`: VPN `0x00403` → PPN `0x80010`, 4 KiB page |

A megapage needs only the first read: the level-1 `CHECK` already finds a leaf.

---

## 9. Verification

Verilator + GoogleTest, built with `-Wall --assert`.

```bash
cd tests/tb/mmu && ./verify_ptw_top.sh
```

### 9.1 Testbench memory

The testbench contains a model of the memory side: it accepts one read at a time (`mem_ready_i = 0` while busy), answers after a configurable `latency`, and can return `mem_err_i` for one chosen address. The page table in it (root at `satp.PPN = 0x80000`) has one entry for each case:

| Table | Index | PTE | Meaning |
|---|---|---|---|
| root | `VPN[1] = 1` | `0x20000401` | pointer to the level-0 table at PPN `0x80001` |
| root | `VPN[1] = 2` | `0x2010004B` | megapage, PPN `0x80400`, A X R V |
| root | `VPN[1] = 3` | `0x2010044B` | megapage with PPN `0x80401` (`PPN[0] ≠ 0`: misaligned) |
| root | `VPN[1] = 4` | (absent, reads 0) | V = 0: invalid |
| root | `VPN[1] = 5` | `0x20000441` | pointer with A set (reserved) |
| level 0 | `VPN[0] = 3` | `0x200040C7` | 4 KiB leaf, PPN `0x80010`, D A W R V |
| level 0 | `VPN[0] = 4` | `0x20000801` | pointer at level 0 |

### 9.2 Tests (`ptw_top_tb.cpp`)

| Test | Checks |
|---|---|
| `IdleAfterReset` | after reset: not busy, no memory request, no refill or fault |
| `FourKiBPagePointerThenLeaf` | full 2-level walk of VPN `0x00403`: refill with PPN `0x80010`, perm `0xC7`, not a megapage, DTLB |
| `MegapageLeafAtLevel1` | VPN `0x00800` stops at level 1: PPN `0x80400`, `mega = 1`, and an ITLB request refills the ITLB |
| `MisalignedMegapagePageFault` | level-1 leaf with `PPN[0] ≠ 0` → page fault |
| `InvalidPteStorePageFault` | V = 0 → page fault, and the fault keeps `is_store = 1`, `is_inst = 0` from the request |
| `PointerWithReservedBitPageFault` | pointer with A set → page fault |
| `PointerAtLevel0PageFault` | pointer found in the level-0 table → page fault |
| `MemErrorAccessFault` | bus error on the first PTE read → access fault (not page fault), `is_inst` kept |
| `FlushInWaitDrainsThenCleanWalk` | with a 5-cycle memory, a flush while waiting for data: no refill or fault for 20 cycles, the walker goes idle once the stale response is drained, and the next walk gives the correct PPN (the stale data wasn't used) |

![ptw_top testbench passing (9 tests)](images/ptw_top_verify_pass.png)

---

## 10. Next steps

- **Stage 2:** the ITLB and DTLB, the permission checks on a hit, forming the PA, the fault causes for the trap logic, and an arbiter to share this single walker between the two TLBs.
- **A/D bits:** the walker never writes PTEs, so A and D are never set by hardware. Stage 2 handles this the Svade way: an access to a page with A = 0 (or a store with D = 0) raises a page fault, and the OS sets the bit.
- **Memory port:** `mem_addr_o` is a 34-bit physical address, and the walker's handshake (accept, then wait for `rvalid`) is different from `tw4_main_memory`'s (hold `MemReq` until `MemReady`). The bridge that connects them and shares memory with the data cache is planned in stage 2, section 10.2.
