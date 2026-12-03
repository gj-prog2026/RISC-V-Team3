# PMP (Physical Memory Protection)

This section covers the PMP: the 16 PMP entries, their CSRs, and the checker that decides if a physical access is allowed. One checker sits on fetch, one on the LSU and one on the page-table walker, so a bad access turns into an access fault before it reaches the caches.

| File | Description |
|---|---|
| `rtl/pmp/pmp_checker.sv` | Combinational checker: TOR / NA4 / NAPOT matching, priority, partial match, permissions |
| `rtl/pmp/pmp_regs.sv` | `pmpcfg0-3` and `pmpaddr0-15`, CSR read/write port, lock and WARL rules |
| `rtl/pmp/pmp.sv` | Top: the CSRs plus three checkers (fetch, LSU, walker) |
| `tests/tb/pmp/pmp_tb.cpp`, `run_pmp_tb.sh` | 20 directed checks, one or two per rule |

`pmp.sv` is not wired into `top.sv` yet, since the core has no CSR file, privilege mode or trap logic (see [Integration Notes](#integration-notes)).

---

## Why PMP

Without protection, every instruction has full power: any program can write anywhere in memory, so a buggy or malicious program can overwrite other code, its data or the trap handler. In the drone example from the project plan, untrusted add-on code could overwrite the flight loop.

Privilege modes say who is running:

| Mode | Who | Trust |
|---|---|---|
| M (3) | firmware / flight-control code, runs from boot | most |
| S (1) | OS kernel (Linux) | |
| U (0) | normal programs | least |

A program can't change its own mode. The only ways across are a trap (up to M-mode at `mtvec`) and `mret` (back down). A mode on its own is only a label, though: something has to enforce it.

PMP is that enforcer for memory. M-mode sets up the regions once (for example: U-mode may read and execute the app code, read and write its own data, nothing else). After that, every fetch, load and store goes through the checker, and a bad S/U access traps back to M-mode before it reaches the cache. The lock bit goes further: a locked region applies to M-mode too and can't be changed until reset, so even buggy M-mode code can't overwrite the flight code.

What it gives our CPU:

1. **The protected CPU**: our main goal. Without PMP, privilege modes protect nothing.
2. **The demo**: an attack program (U-mode code trying to overwrite the flight loop or jump into M-mode code) succeeds with PMP off and traps with it on.
3. **Linux**: OpenSBI runs in M-mode and uses PMP to hide its own memory from the kernel, so the boot expects the PMP CSRs.
4. **The MMU**: page tables protect virtual memory per process, PMP protects physical memory underneath. That's why the walker has its own port: PTE reads are checked too.

---

## PMP entries

Each entry has a config byte in `pmpcfg` and an address in `pmpaddr`. `pmpaddr` holds bits 33:2 of the physical address, so the checker works in word units.

```
pmpcfg byte: [ L | 0 0 |  A  | X | W | R ]
               7   6 5   4 3   2   1   0
```

| Field | Use |
|---|---|
| L | locked: M-mode is checked too, and writes are ignored until reset |
| A | 0 OFF, 1 TOR, 2 NA4, 3 NAPOT |
| X | fetch allowed |
| W | store / SC / AMO allowed |
| R | load / LR / AMO / PTE read allowed |

| CSR | Address |
|---|---|
| `pmpcfg0-3` | `0x3A0-0x3A3`, four config bytes each |
| `pmpaddr0-15` | `0x3B0-0x3BF` |

| Mode | Region |
|---|---|
| TOR | `pmpaddr[i-1] <= addr < pmpaddr[i]`, entry 0 uses 0 as its bottom |
| NA4 | the 4-byte word at `pmpaddr[i]` |
| NAPOT | `k` trailing ones in `pmpaddr` give a `2^(k+3)`-byte aligned region, all ones means everything |

Rules for an access:

- The lowest-numbered entry that matches any byte of the access decides.
- If it matches only some of the bytes, the access fails, even in M-mode.
- M-mode skips the R/W/X check unless the entry is locked.
- If nothing matches, M-mode is allowed and S/U are denied.
- An AMO needs both R and W.

---

## Modules

### `pmp_checker`

| Inputs | Outputs | Job |
|---|---|---|
| `pmpcfg`, `pmpaddr`, `Priv`, `Addr[33:0]`, `Size`, `NeedR`, `NeedW`, `NeedX` | `Fault` | Matches the access against all 16 entries and applies the rules above |

- `lo` and `hi` are the first and last word the access touches. `hi = lo + 1` for a misaligned word or a half at byte 3.
- `match()` checks one word against one entry. For NAPOT, `mask = pmpaddr ^ (pmpaddr + 1)` covers the trailing ones and the zero above them, and the word matches when it equals `pmpaddr` outside the mask.
- The decision loop goes from entry 15 down to 0, so the lowest-numbered match ends up deciding.

### `pmp_regs`

| Inputs | Outputs | Job |
|---|---|---|
| `CsrWrite`, `CsrAddr`, `CsrWData` | `CsrRData`, `CsrHit`, `pmpcfg`, `pmpaddr` | Holds the PMP CSRs, read is combinational, write on the clock edge |

Write rules:

- a locked entry ignores writes to its config byte and its `pmpaddr`
- a locked TOR entry also locks the `pmpaddr` below it, since that is its bottom
- bits 6:5 read as 0, and R=0 W=1 (reserved) is stored as W=0
- locks only clear on reset

`CsrHit` tells the CSR file the address belongs to the PMP, so it can mux in `CsrRData`.

### `pmp` (top)

| Group | Signals | Notes |
|---|---|---|
| CSR | `CsrWrite`, `CsrAddr`, `CsrWData`, `CsrRData`, `CsrHit` | from the CSR file |
| Privilege | `Priv`, `Mprv`, `Mpp` | current mode and `mstatus` |
| Fetch | `IAddr` -> `IFault` | word fetch, needs X, uses `Priv` |
| LSU | `DAddr`, `DSize`, `DRead`, `DWrite` -> `DFault` | uses MPP when MPRV = 1 in M-mode |
| Walker | `PAddr[33:0]` -> `PFault` | PTE read, needs R, always checked as S-mode |

---

## Design decisions

### One checker per port

Fetch, the LSU and the walker can all access memory in the same cycle, so each gets its own copy of `pmp_checker`. They share one `pmp_regs`. The checker is combinational, so the fault is known in the same cycle as the address, with no extra stall.

### Checking the first and last word

A word at `...3` touches two words. Regions are one continuous range, so if both ends are in the same region the whole access is. Checking `lo` and `hi` is enough to spot a partial match without checking every byte.

### Walker address is 34 bits

Sv32 physical addresses are 34 bits (22-bit PPN + 12-bit offset), and Ginger's `ptw_top` gives `mem_addr_o[33:0]`. If the top 2 bits were cut off, a bad PTE pointing above 4 GB would wrap onto low memory and be checked as the wrong address. Fetch and the LSU stay 32 bits for now, since the core has no MMU yet.

### Walker is always S-mode

The spec treats page-table reads as S-mode accesses, whatever mode started the walk, so `pmp.sv` ties the walker checker's `Priv` to S.

### MPRV in `pmp.sv`

With `mstatus.MPRV = 1`, M-mode loads and stores are checked as the mode in `MPP` (OpenSBI uses this). Fetch isn't affected. This is done once in `pmp.sv` so the checker only ever sees the effective mode.

---

## Testing

The testbench sets up entries through the CSR port, like software would, and checks 20 accesses whose answers are worked out by hand.

| Test | What it checks |
|---|---|
| reset | M-mode allowed, S/U denied with no entries set |
| TOR | `[0x1000, 0x2000)` with R X: first word allowed, word just after denied, store denied |
| NA4 / NAPOT | NA4 word and the next word, last word of a 4 KB NAPOT and the word after, no X |
| priority | A smaller entry 0 with no permissions wins over a bigger entry 1 |
| partial match | A word across the end of a region fails in S and M-mode |
| lock | M-mode obeys a locked entry, M-mode outside it is fine, a write can't unlock it |
| WARL | R=0 W=1 is stored as W=0 |
| MPRV | An M-mode store with MPRV = 1, MPP = U is checked as U-mode |
| 34-bit walker | A walker address with bit 32 set doesn't wrap onto low memory |

All 20 checks pass.

![run_pmp_tb.sh: all 20 checks passed](images/pmp_tb_pass.png)

To check that the tests can actually catch bugs, I broke the checker on purpose three times (no partial match check, `<=` instead of `<` in TOR, M-mode ignoring locks). The testbench failed every time, then passed again with the real code.

---

## How to Run

From the repo root:

```bash
conda deactivate
bash tests/tb/pmp/run_pmp_tb.sh
```

---

## Integration Notes

- The CSR file forwards `0x3A0-0x3BF` to the CSR port and muxes `CsrRData` when `CsrHit`. It also drives `Priv`, `Mprv` and `Mpp`.
- Fetch checks the PC, the LSU checks `ALUResult` in the Memory stage, and the walker checks each PTE address.
- A fault is carried down the pipe with the instruction and raises cause 1 (fetch), 5 (load) or 7 (store/AMO) with `mtval` = the address.
- A walker fault takes the cause of the access that started the walk (1, 5 or 7), not a page fault. `PFault` can drive `ptw_top`'s `mem_err_i`, but `ptw_fsm` only reads it with `mem_rvalid_i`, so the glue has to block the memory request and return `rvalid` + `err` itself.
- Not done yet: wiring into `top.sv`. It needs the CSR file and trap logic.
