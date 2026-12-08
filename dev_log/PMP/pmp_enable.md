# PMP Enable Development Log

[pmp.md](pmp.md) was my first, standalone PMP. The CPU now uses this integrated version instead. This log covers turning it on inside the pipelined core (`rtl/top.sv`), now that Honglin's `privilege_unit` holds the CSRs (`pmpcfg`, `pmpaddr`, `mseccfg`) and the `pmp_access_checker` instances.

| Stage | Summary |
|-------|---------|
| [1](#stage-1-before) | PMP ports were tied off: no fetch or data checks |
| [2](#stage-2-fetch-check) | Fetch: check the physical fetch address, a denied fetch becomes a NOP carrying cause 1 |
| [3](#stage-3-data-check) | Load/store: check the physical data address, kill the access, raise cause 5 / 7 |
| [4](#stage-4-fixing-the-existing-tests) | PMP denies S/U by default, so the old tests needed an allow-all entry |
| [5](#stage-5-pmps-test) | New `pmp.s`: 5 checks for U-mode load / store / fetch and M-mode with and without lock |
| [6](#stage-6-boot-rom-size) | Boot ROM 512 B → 4 KB to match its `0xBFC00000-0xBFC00FFF` region |
| [7](#stage-7-regression) | Full regression, boot, UART and PLIC all pass |

## Stage 1: Before

The `privilege_unit` already had PMP ports, but `top.sv` tied them off:

```systemverilog
.FetchRequest  (1'b0),
.FetchPA       ({2'b00, PC_F}),
.FetchPMPFault (),
//no PMP checks yet (nothing sets PMP regions before OpenSBI)
.DataRead (1'b0), .DataWrite (1'b0), .DataPA (34'b0), .DataSize (2'd0),
.DataPMPFault (),
```

So any mode could fetch, load and store anywhere. Note the old fetch port used `PC_F`, which is a virtual address once Sv32 is on; PMP must see the physical one.

## Stage 2: Fetch check

New signal `FetchPMPFault_F`: 1 when PMP denies executing at the fetch address.

- **Input:** `FetchPA34_F` (the 34-bit physical address out of the MMU), with `FetchRequest = 1`.
- **Turn the fetch into a fault:** same path the MMU fetch fault already used. The instruction going into `pipe_FD` is replaced by a NOP (`0x00000013`), and the fault rides down the pipe with it:

```systemverilog
FetchFault_D <= MmuFetchFault || FetchPMPFault_F;
FetchCause_D <= MmuFetchFault ? MmuFetchCause : 5'd1;   // MMU fault wins, else instruction access fault
```

- **Hazard unit:** a denied fetch never goes to memory, so it must not stall as an i-cache miss:

```systemverilog
.ICacheMiss ((ICacheMiss && !MmuFetchFault && !FetchPMPFault_F) || MmuFetchStall || ...)
```

The trap is taken in the Memory stage like every other fetch fault, with `mepc = mtval = PC`.

## Stage 3: Data check

Two signals, because the data checker can be wrong while the MMU is still walking:

- `DataPMPRaw_M`: the checker's raw output for `DataPA34_M`.
- `DataPMPFault_M = DataPMPRaw_M && !MmuDataStall`: only trust it once the address is real (translated).

Wiring into `privilege_unit`:

```systemverilog
.DataRead (LoadReq_M), .DataWrite (StoreReq_M),
.DataPA   (DataPA34_M), .DataSize (funct3_M[1:0]),
.DataPMPFault (DataPMPRaw_M),
```

A denied access must never reach memory, so it joins `MemKill_M`, which already blocks the load / store / AMO / LR / SC enables:

```systemverilog
assign MemKill_M = RedirectPending_M || MmuDataStall || DataPMPFault_M;
```

And it joins the data fault, with priority **misaligned → MMU page fault → PMP access fault**:

```systemverilog
.DataFaultValid (DataMisaligned_M || MmuDataFault || DataPMPFault_M),
.DataFaultCause (DataMisaligned_M ? (StoreReq_M ? 5'd6 : 5'd4) :
                 MmuDataFault     ? MmuDataCause : (StoreReq_M ? 5'd7 : 5'd5)),
```

`mtval` is `ALUResult_M`, the faulting address.

The page-table walker port (`WalkPA`) is still tied off; PTE reads are not PMP-checked yet.

## Stage 4: Fixing the existing tests

**Error: `priv_trap`, `mmu`, `priv_irq` and `plic` started failing.** With PMP on, an access that matches no entry is allowed in M-mode but **denied in S/U-mode**. These tests drop to S or U-mode without setting up any PMP region, so every S/U fetch faulted.

Fix: the same thing OpenSBI does before jumping to Linux, one allow-all entry:

```asm
# PMP entry 0: whole address space, RWX for S/U (same as OpenSBI)
li      t0, -1
csrw    pmpaddr0, t0
li      t0, 0x1F       # A = NAPOT, X W R = 111
csrw    pmpcfg0, t0
```

Added to `priv_trap.s`, `mmu.s`, `priv_irq.s` and `plic.s`. With this, the existing regression passes again with PMP enabled (28/28, before `pmp.s` was added):

![run_top_tb.sh after enabling PMP: all 28 runs passed](images/cpu_boot_linux_without_fpu_pmp_en_test_pass.png)

## Stage 5: pmp.s test

`tests/asm/pmp.s` checks PMP end to end through the real pipeline and trap handler. Setup:

- **Entry 0:** the region under test (16-byte NAPOT at `0x1000`, so `pmpaddr0 = (0x1000 >> 2) | ((16 >> 3) - 1) = 0x401`).
- **Entry 1:** allow-all NAPOT RWX, so the rest of the U-mode code can still run. Entry 0 has priority because the lowest match wins.
- The handler records `mcause` (s2), `mepc` (s3), `mtval` (s4) and counts traps (s6). An `ecall` from U goes back to M.

| Check | Mode | Entry 0 | Access | Expected |
|-------|------|---------|--------|----------|
| 1 | U | NAPOT, no RWX (`0x18`) | load | cause 5, `mtval` = address, `rd` not written |
| 2 | U | NAPOT, R only (`0x19`) | store | cause 7, memory unchanged |
| 3 | U | NAPOT, R W no X (`0x1B`) over `noexec` | fetch | cause 1, `mepc` = `mtval` = `noexec` |
| 4 | M | NAPOT, no RWX, **unlocked** | load | allowed, no trap, value read |
| 5 | M | NAPOT, no RWX, **locked** (`0x98`) | load | cause 5, even in M-mode |

Check 5 must be last: the L bit can't be cleared until reset. For check 3 the handler can't skip `mepc` (it can't be fetched), so it resumes at a recovery address in M-mode instead.

`a0 = 0x600D` if all pass, `0xBADn` if check `n` fails. Added to `tests/run_top_tb.sh` as `"pmp:600D"`.

```bash
./tests/run_top_tb.sh
```

![run_top_tb.sh with pmp.s: all 30 runs passed](images/pmp_s_pass.png)

**Test summary:**

- All 5 checks in `pmp.s` pass: U-mode load, store and fetch are blocked with the right cause and `mtval`, and M-mode is only blocked by a locked entry.
- All 30 runs pass (15 programs, with and without the data cache).

## Stage 6: Boot ROM size

The boot ROM region is `0xBFC00000-0xBFC00FFF` (4 KB), but `instr_mem` in `ifu.sv` only had 9 address bits (512 B), so addresses above 512 B aliased back onto the start of the ROM. Changed to match the region:

```systemverilog
instr_mem #(.ADDRESS_WIDTH(12)) imem (
    .addr  (FetchPA[11:0]),
    .instr (rom_instr)
);
```

## Stage 7: Regression

```bash
bash tests/boot/run_boot_tb.sh
bash tests/tb/uart/run_uart_tb.sh
```

![run_boot_tb.sh after enabling PMP: both configs pass](images/run_boot_pass_after_pmp_en.png)

![run_uart_tb.sh with PMP enabled: 4 passed, 0 failed](images/run_uart_pass_with_pmp_en.png)

**Test summary:**

- The boot flow (boot ROM, fake OpenSBI, fake kernel) still passes with PMP on, with and without the data cache.
- UART and PLIC pass with PMP on (`plic.s` now has the allow-all entry).

## Next

- Wire the walker port (`WalkRead`, `WalkPA`, `WalkPMPFault`) so PTE reads are checked as S-mode reads, using the 34-bit address from `ptw_top`.
- `tests/boot/run_boot_tb.sh` still prints "instr_mem holds 512"; update it to 4096 to match the new ROM size.
- Run the OpenSBI / Linux boot with PMP on, since OpenSBI sets up its own PMP entries to hide its memory from Linux.
