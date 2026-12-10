# PMP Development Log

> This is the initial standalone version, kept on `feature/pmp`. The CPU now uses the integrated PMP in the privilege unit, which follows the same rules. See [pmp_enable.md](pmp_enable.md).

PMP (Physical Memory Protection): 16 entries, their CSRs, and a checker that decides if a physical access is allowed. One checker sits on fetch, one on the LSU and one on the page-table walker, so a bad access becomes an access fault before it reaches the caches.

| Stage | Summary |
|-------|---------|
| [1](#stage-1-pmp) | PMP; built it standalone since the core has no CSR file or traps yet |
| [2](#stage-2-the-checker) | `pmp_checker.sv`: TOR / NA4 / NAPOT matching, priority, partial match, permissions |
| [3](#stage-3-the-csrs) | `pmp_regs.sv`: `pmpcfg0-3` and `pmpaddr0-15`, lock and WARL rules |
| [4](#stage-4-three-checkers-in-one-top) | `pmp.sv`: one checker per port, MPRV, walker always S-mode |
| [5](#stage-5-34-bit-walker-address) | Widened the walker port to 34 bits so a bad PTE can't wrap onto low memory |
| [6](#stage-6-testing) | 20 hand-worked checks; broke the checker on purpose three times to check the tests catch it; all pass |

## Block diagram

![PMP unit block diagram](images/pmp_block_diagram.png)

The PMP unit: `pmp_regs` holds the 16 entries written through the CSR file, and three checkers (fetch, data, page-table walker) match the access against them with TOR / NA4 / NAPOT and the selected privilege. A failed check goes to the privilege unit as an access fault.

## Stage 1: PMP

Privilege modes (M = firmware, S = Linux kernel, U = programs) only say who is running. Something has to enforce them, or any program can write anywhere, for example U-mode add-on code overwriting the flight loop. PMP is that enforcer for memory: M-mode sets up regions once, then every fetch, load and store is checked, and a bad S/U access traps to M-mode. A locked region applies to M-mode too and can't be changed until reset.

We need it for the protected CPU and the attack demo, and because OpenSBI uses PMP to hide its memory from Linux. Page tables protect virtual memory per process; PMP protects physical memory underneath, so PTE reads are checked too.

The core had no CSR file, privilege mode or trap logic yet, so I built the PMP standalone with clean ports.

## Stage 2: The checker

Each entry has a config byte in `pmpcfg` and an address in `pmpaddr` (bits 33:2 of the physical address, so the checker works in words).

Layout of one `pmpcfg` byte:

| Bit | Field | Meaning |
|-----|-------|---------|
| 7 | `L` | Lock. Makes the entry read-only and applies it to M-mode too |
| 6:5 | (reserved) | Always 0 |
| 4:3 | `A` | Address mode: 0 = OFF, 1 = TOR, 2 = NA4, 3 = NAPOT |
| 2 | `X` | Execute allowed |
| 1 | `W` | Write allowed |
| 0 | `R` | Read allowed |

`A` picks the region type: TOR (`pmpaddr[i-1] <= addr < pmpaddr[i]`), NA4 (one word) or NAPOT (`k` trailing ones give a `2^(k+3)`-byte region). For NAPOT, `mask = pmpaddr ^ (pmpaddr + 1)` covers the trailing ones and the zero above them.

Rules:

- The lowest-numbered matching entry decides. The loop goes from 15 down to 0 so the lowest match wins.
- A partial match fails, even in M-mode. A word at `...3` touches two words, so the checker checks the first and last word (`lo`, `hi`). Regions are one continuous range, so that's enough.
- M-mode skips R/W/X unless the entry is locked. No match: M allowed, S/U denied. AMOs need R and W.

It's combinational, so the fault is known in the same cycle as the address, with no extra stall.

## Stage 3: The CSRs

`pmp_regs.sv` holds `pmpcfg0-3` (`0x3A0-0x3A3`) and `pmpaddr0-15` (`0x3B0-0x3BF`). Reads are combinational, writes on the clock edge, and `csr_hit` tells the CSR file to mux in `csr_rdata`.

- A locked entry ignores writes to its config and its `pmpaddr`.
- A locked TOR entry also locks the `pmpaddr` below it, since that is its bottom.
- WARL: bits 6:5 read as 0, and R=0 W=1 (reserved) is stored as W=0
- Locks only clear on reset

## Stage 4: Three checkers in one top

Fetch, the LSU and the walker can all access memory in the same cycle, so `pmp.sv` has three copies of `pmp_checker` sharing one `pmp_regs`.

- **Fetch:** `i_addr` → `i_fault`, needs X.
- **LSU:** `d_addr`, `d_size`, `d_read`, `d_write` → `d_fault`. With `mstatus.MPRV = 1`, M-mode loads and stores are checked as the mode in `MPP` (OpenSBI uses this). I did this once in `pmp.sv`, so the checker only sees the effective mode.
- **Walker:** `p_addr` → `p_fault`, needs R. The spec treats PTE reads as S-mode whatever started the walk, so `priv` is tied to S.

## Stage 5: 34-bit walker address

**Error: a bad PTE could wrap onto low memory.** The walker port was 32 bits, but Sv32 physical addresses are 34 bits and Ginger's `ptw_top` gives `mem_addr_o[33:0]`. Cutting the top 2 bits means a PTE pointing above 4 GB gets checked as the wrong address. Fixed by making the checker address 34 bits; fetch and the LSU are zero-extended, since the core has no MMU yet.

## Stage 6: Testing

The testbench sets up entries through the CSR port like software would, then checks accesses against answers I worked out by hand.

```bash
bash tests/tb/pmp/run_pmp_tb.sh
```

![run_pmp_tb.sh: all 20 checks passed](images/pmp_tb_pass.png)

**Test summary:**

- Reset, TOR edges, and NA4 and NAPOT edges.
- The lowest matching entry wins, and a partial match fails in S and M-mode.
- A locked entry ignores writes (including one that tries to unlock it) and applies to M-mode.
- WARL bits, MPRV, and a 34-bit walker address.
- I broke the checker on purpose three times (no partial-match check, `<=` instead of `<` in TOR, M-mode ignoring locks). The testbench failed each time. All 20 checks pass with the real code.
