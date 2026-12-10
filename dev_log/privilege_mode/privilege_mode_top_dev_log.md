# Privilege Mode — Architecture and Integration

## Architecture and Data Path

We started by breaking the privilege architecture into several smaller units instead of putting everything into one large module. This makes the design easier to understand, debug and test separately.

The architecture is mainly divided into:

- `system_decoder.sv` — decodes CSR and privileged instructions.
- `instruction_check.sv` — checks instruction encodings and floating-point rounding modes in Execute.
- `csr_access_check.sv` — checks CSR access permissions.
- `csr_alu.sv` — performs CSR operations.
- `csr_file.sv` — stores and updates CSR state.
- `exception_unit.sv` — collects synchronous exceptions.
- `interrupt_unit.sv` — checks and selects eligible interrupts.
- `trap_controller_unit.sv` — handles trap entry, return and PC redirection.
- `wfi_unit.sv` — manages the CPU waiting state.
- `pmp_access_check.sv` — checks physical access permissions for instruction fetches, data accesses and Sv32 page-table reads.
- `privilege_unit.sv` — connects the CSR, trap, WFI and PMP logic and manages the current privilege mode.
- `client.sv` (module `clint`) and `plic.sv` — supply the timer and interrupt signals from the CPU peripherals.

In the final CPU, `rtl/top.sv` connects the privilege unit at the Memory-stage commit boundary. In Decode, `control_unit` uses `system_decoder` to produce `SystemUsesRs1_D`, `SystemUsesRs2_D` and `CsrWritesRd_D` for hazard detection. We carry the instruction through Execute and latch it in Memory together with the forwarded `rs1` operand. A second instance of the decoder, `sysdec_M`, decodes `Instr_M` to generate the CSR requests and privileged instruction controls used at commit.

The CSR file acts as the central storage unit, while the privilege unit coordinates instruction retirement, mode switching, pipeline flushing and PC redirection.

We use three PMP checkers, each with a 34-bit physical address input. Fetch uses the current privilege mode. For an explicit load or store in M-mode with MPRV set, the data checker uses MPP. The walker checks each page-table entry as a 4-byte S-mode read.

## Interfaces

The table follows the ports of `privilege_inst` in `rtl/top.sv`.

| Interface | Purpose |
|---|---|
| `clk`, `rst` | CPU clock and synchronous active-high reset |
| `Valid`, `PC`, `Instr`, `RS1Data` | `Valid_M`, `PC_M`, `Instr_M` and `RS1Data_M` describe the instruction at commit. The operand comes from `FwdA_E` |
| `CSRValid`, `CSRAddr`, `CSROp`, `CSRImm`, `uimm` | `sysdec_M` drives `CsrValid_M`, `CsrAddr_M`, `CsrOp_M` and `CsrImm_M`. `Instr_M[19:15]` supplies the immediate |
| `CSRReadReq`, `CSRWriteReq`, `CSRRegWriteReq` | `CsrRead_M`, `CsrWrite_M` and `CsrRd_M` request a CSR read, a CSR write and an integer register write |
| `CSRResult`, `CSRRegWriteEn`, `CSRReadEn` | `CSRResult_M` and `CSRRegWriteEn_M` carry the old value and its write enable to Writeback. The separate read-enable output is open |
| `ECALL`, `EBREAK`, `MRET`, `SRET`, `WFI`, `SFENCE_VMA` | `sysdec_M` drives `Ecall_M`, `Ebreak_M`, `Mret_M`, `Sret_M`, `Wfi_M` and `Sfence_M` |
| `IllegalInstruction`, `IllegalSystem` | `Illegal_M` carries the Execute-stage check. `IllegalSystem_M` comes from `sysdec_M` |
| `InstrAddrMisaligned`, `TargetAddress` | `Misaligned_M` and `TargetAddress_M` carry the result of checking a taken branch or jump in Execute |
| `FetchFaultValid`, `FetchFaultCause`, `FetchFaultTval` | `FetchFault_M`, `FetchCause_M` and `FetchTval_M` bring a fetch fault and its virtual address to commit |
| `DataFaultValid` | Asserted by `DataMisaligned_M`, `MmuDataFault`, `DataPMPFault_M`, `ClintError_M` or `IoAtomicFault_M` |
| `DataFaultCause`, `DataFaultTval` | Alignment faults take priority. MMU faults use `MmuDataCause` and `MmuDataTval`. Other data faults use the effective address in `ALUResult_M` |
| `NormalCommit`, `Retire` | `NormalCommit_M` gates normal writeback. The CSR file uses `Retire` to count normal commits and legal trap returns in `minstret`. The exported `Retire` port is open |
| `TrapReady`, `InterruptBoundary`, `InterruptPC` | `!Stall_M` grants commit or trap acceptance. Decode, Execute and Memory must all be empty for `InterruptBoundary`. `PC_F` supplies the interrupt resume PC |
| `InterruptRequest`, `WFIStall` | Either signal asserts `StopFetch` while the pipeline drains for an interrupt or the CPU waits in WFI |
| `RedirectPending`, `RedirectValid`, `RedirectPC` | `RedirectPending_M` blocks younger FPU issue. `PrivilegeRedirect` selects `PrivilegePC` at the IFU when the redirect is accepted |
| `TrapEnter`, `TrapFlush`, `PrivilegeFlush` | `TrapEnter_M` suppresses writeback for the trapping instruction. The pipeline uses `PrivilegeFlush`, which combines trap and return flushes with serialization. The separate `TrapFlush` output is open |
| `MSIP`, `MTIP`, `mtime`, `MEIP`, `SEIP` | CLINT supplies `Msip`, `Mtip` and `MTime`. The UART drives PLIC source 1, and the PLIC drives `Meip` and `Seip` |
| `Current_mode`, `mstatus` | `CurrentMode` and the MPRV, MPP, SUM and MXR fields of `Mstatus` feed the MMU |
| `satp`, `SatpMode`, `SatpPPN` | The MMU takes `satp[31]` on `satp_mode_i` and `satp[21:0]` on `satp_ppn_i`. The full-width `satp` output is open |
| `SFENCE_VMACommit` | `SfenceCommit` is registered as `MmuSfence` and reaches the MMU's `sfence_i` one cycle after commit |
| `pmpcfg`, `pmpaddr`, `mseccfg` | Configure the three PMP checkers inside `privilege_unit`. The corresponding outputs on `privilege_inst` are open |
| `FetchRequest`, `FetchPA`, `FetchPMPFault` | `FetchCheck_F` requests an execute check on `FetchPA34_F`. `FetchPMPFault_F` blocks the instruction read |
| `DataRead`, `DataWrite`, `DataPA`, `DataSize`, `DataPMPFault` | Check `LoadReq_M` and `StoreReq_M` at `DataPA34_M` using `funct3_M[1:0]`. The pipeline uses `DataPMPRaw_M` as `DataPMPFault_M` once translation completes successfully |
| `WalkRead`, `WalkWrite`, `WalkPA`, `WalkPMPFault` | `PtwReq` requests a read at `PtwAddr34`. `WalkWrite` is tied low. On a denial, `ptw_memory_port` blocks the RAM read and returns an error |
| `FPInstruction`, `FPUStateDirty`, `FPUFlagsValid`, `FPUFlags` | `FpInstr_M` and `FpDirty_M` describe the instruction at commit. `FlagsValid` and `Flags` arrive when the FPU completes an operation |
| `frm`, `fflags` | `frm` feeds the FPU and `instruction_check`. Software reads accumulated flags through the CSR file. The separate `fflags` output is open |

## Problems and Fixes

**1. Updating architectural state too early**

Updating CSRs directly in the Decode or Execute stage could allow instructions from a wrong branch prediction path to change CPU state. We moved software CSR writes to the commit boundary and added valid and commit checks.

**2. Instructions using outdated CSR state**

Back-to-back CSR instructions could read old values before the previous instruction had finished. Changes to `mstatus` could also affect instructions already in the pipeline. We chose a conservative serialization approach. When a CSR instruction, SFENCE.VMA or WFI commits normally, we flush younger instructions and redirect the PC to `PC + 4`. WFI also stops instruction fetching until the CPU wakes up.

**3. Unclear ownership of privilege state**

Both the CSR file and trap logic need access to the current privilege mode. To avoid maintaining conflicting copies, we made `privilege_unit` the single owner of `Current_mode`. The CSR file stores the previous privilege mode in MPP or SPP.

**4. Coordinating privilege operations with the pipeline**

A trap redirect could conflict with branch prediction or pipeline stalls. We gave the Memory-stage privilege redirect priority over an Execute-stage branch redirect at the IFU. While a redirect is pending, `RedirectPending_M` blocks younger FPU operations from issuing. `MemKill_M` suppresses memory and peripheral accesses from a faulting instruction. If older floating-point results are still outstanding when a redirect or interrupt is ready, `WaitForFP_M` holds the pipeline until their flags reach the CSR file.