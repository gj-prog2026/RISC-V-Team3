# Secure RISC-V CPU – Project Plan

**Deadline:** 12 Dec 2026

---

## Goals

1. **Core CPU:** a working RV32 CPU with a 5-stage pipeline, hazard unit, FPU, MDU and L1/L2 caches.
2. **Version A – Protected CPU (guaranteed):** privilege modes, traps and PMP isolate critical code (for instance, code to maintain flight in a drone) from untrusted code.
3. **Version B – Protected computer (stretch):** S-mode, Sv32 paging and an MMU so the CPU could host an OS with isolated processes.
4. **Demo:** run attack programs against the CPU, with each defence off (attack succeeds) and on (CPU traps).
> Note: we are aiming to implement version A quite certainly with version B being a stretch goal if we have time

---

## Timeline

| Dates | Work | Gate |
|---|---|---|
| 18 – 24 Nov | Single-cycle core to check instructions; FPU, MDU, cache, CSR file and PMP checker built as standalone modules with their own testbenches | — |
| 18 – 24 Nov | Pipeline + basic hazard unit (forwarding, load-use stall, branch flush) on its own branch | Pipeline merged to `main` ~24 Nov |
| 24 – 27 Nov | Connect FPU, MDU and caches to the pipelined core; add privilege modes + traps | **27 Nov – core gate** |
| 28 Nov – 1 Dec | PMP, no-execute, lock bit + first attack programs | **1 Dec – safe demo point (Story A)** |
| 2 – 7 Dec | MMU + Sv32 on its own branch (stretch) | **7 Dec – merge only if all tests pass** |
| 8 – 12 Dec | Full regression, demo rehearsal, report + declaration | **12 Dec – deadline** |

### Hazard unit, built up in steps

1. Basic: forwarding, load-use stall, branch flush
2. "Busy" stall from MDU / FPU
3. "Not ready" stall from cache misses
4. Trap flush + redirect PC to `mtvec`

---

## Current planned system structure

```
project/
├── rtl/
│   ├── top.sv              # CPU + cache + memory integration
│   ├── core/               # pipeline stages
│   │   ├── fetch/          # IF: PC register, PC + 4, next-PC select
│   │   ├── decode/         # ID: decoder, register file, immediate generator
│   │   ├── execute/        # EX: ALU, branch compare
│   │   ├── memory/         # MEM: load / store formatting
│   │   └── writeback/      # WB: result select
│   ├── hazard/             # forwarding, stalls, flushes
│   ├── mdu/                # multiply / divide (M extension)
│   ├── fpu/                # floating point (F extension)
│   ├── cache/              # L1 I-cache, L1 D-cache, L2
├── tb/
│   ├── verifications/      # one testbench per module
├── dev_log/                # diagrams, description of design choice as we progress
└── docs/                   # personal statements, declaration, project plans
```
